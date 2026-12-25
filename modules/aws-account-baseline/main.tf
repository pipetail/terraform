data "aws_regions" "enabled" {
  count = var.regions == null ? 1 : 0
}

locals {
  regions = var.regions == null ? toset(data.aws_regions.enabled[0].names) : var.regions
}

resource "aws_ebs_encryption_by_default" "this" {
  for_each = var.ebs_encryption_enabled ? local.regions : []

  region  = each.key
  enabled = true
}

resource "aws_ebs_snapshot_block_public_access" "this" {
  for_each = var.ebs_snapshot_public_access_blocked ? local.regions : []

  region = each.key
  state  = "block-all-sharing"
}

resource "aws_ec2_instance_metadata_defaults" "this" {
  for_each = var.imdsv2_required ? local.regions : []

  region                      = each.key
  http_tokens                 = "required"
  http_put_response_hop_limit = var.imds_hop_limit
}

# data.aws_vpc fails in a Region whose default VPC was deleted.
data "aws_vpcs" "default" {
  for_each = var.default_security_groups_closed ? local.regions : []

  region = each.key

  filter {
    name   = "is-default"
    values = ["true"]
  }
}

# Without ingress and egress blocks the provider removes every rule of the group.
resource "aws_default_security_group" "default_vpc" {
  for_each = { for region, vpcs in data.aws_vpcs.default : region => vpcs.ids[0] if length(vpcs.ids) > 0 }

  region = each.key
  vpc_id = each.value
}

resource "aws_s3_account_public_access_block" "this" {
  count = var.s3_public_access_blocked ? 1 : 0

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_accessanalyzer_analyzer" "this" {
  for_each = var.access_analyzer_enabled ? local.regions : []

  region        = each.key
  analyzer_name = var.access_analyzer_name
  type          = "ACCOUNT"
}

resource "aws_iam_account_password_policy" "this" {
  #checkov:skip=CKV_AWS_9:NIST SP 800-63B advises against periodic expiry, so it is opt-in through max_age_days
  count = var.password_policy_enabled ? 1 : 0

  minimum_password_length        = var.password_policy.minimum_length
  password_reuse_prevention      = var.password_policy.reuse_prevention
  max_password_age               = var.password_policy.max_age_days
  require_lowercase_characters   = true
  require_uppercase_characters   = true
  require_numbers                = true
  require_symbols                = true
  allow_users_to_change_password = true
}

locals {
  # CreateDetector turns on every feature left out here, except RUNTIME_MONITORING, and AWS bills
  # it after the free trial.
  guardduty_feature_options = {
    S3_DATA_EVENTS         = []
    EKS_AUDIT_LOGS         = []
    EBS_MALWARE_PROTECTION = []
    RDS_LOGIN_EVENTS       = ["RDS_DATA_RISK"]
    LAMBDA_NETWORK_LOGS    = []
    RUNTIME_MONITORING     = ["EC2_AGENT_MANAGEMENT", "ECS_FARGATE_AGENT_MANAGEMENT", "EKS_ADDON_MANAGEMENT"]
    AI_PROTECTION          = []
  }
}

resource "aws_guardduty_detector" "this" {
  #checkov:skip=CKV2_AWS_3:The module covers one account and does not assume access to its organization
  #checkov:skip=CKV_AWS_238:Checkov cannot evaluate enable, which is false only for guardduty_suspended_regions
  for_each = var.guardduty_regions

  region = each.key
  enable = !contains(var.guardduty_suspended_regions, each.key)

  lifecycle {
    precondition {
      condition = alltrue([
        for option in var.guardduty_feature_options :
        anytrue([for feature in var.guardduty_features : contains(local.guardduty_feature_options[feature], option)])
      ])
      error_message = "guardduty_feature_options has an option whose feature is not in guardduty_features."
    }

    precondition {
      condition     = length(setsubtract(var.guardduty_suspended_regions, var.guardduty_regions)) == 0
      error_message = "guardduty_suspended_regions has a Region that is not in guardduty_regions."
    }
  }
}

resource "aws_guardduty_detector_feature" "this" {
  for_each = {
    for pair in setproduct(var.guardduty_regions, keys(local.guardduty_feature_options)) :
    "${pair[0]}/${pair[1]}" => { region = pair[0], name = pair[1] }
    if !contains(lookup(var.guardduty_unsupported_features, pair[0], []), pair[1])
  }

  region      = each.value.region
  detector_id = aws_guardduty_detector.this[each.value.region].id
  name        = each.value.name
  status      = contains(var.guardduty_features, each.value.name) ? "ENABLED" : "DISABLED"

  dynamic "additional_configuration" {
    for_each = contains(var.guardduty_features, each.value.name) ? local.guardduty_feature_options[each.value.name] : []

    content {
      name   = additional_configuration.value
      status = contains(var.guardduty_feature_options, additional_configuration.value) ? "ENABLED" : "DISABLED"
    }
  }
}

resource "aws_cloudwatch_event_rule" "guardduty_findings" {
  for_each = var.guardduty_regions

  region      = each.key
  name        = var.guardduty_rule_name
  description = "GuardDuty findings of severity ${var.guardduty_minimum_severity} or higher"

  event_pattern = jsonencode({
    source        = ["aws.guardduty"]
    "detail-type" = ["GuardDuty Finding"]
    detail = {
      severity = [{ numeric = [">=", var.guardduty_minimum_severity] }]
    }
  })
}

# aws-events-to-slack reads findings only from SNS, which can call a function in another Region.
resource "aws_sns_topic" "guardduty_findings" {
  #checkov:skip=CKV_AWS_26:EventBridge cannot publish to a topic encrypted with the AWS managed SNS key, and a customer managed key costs 1 USD a month per Region
  for_each = var.guardduty_regions

  region = each.key
  name   = var.guardduty_topic_name
}

resource "aws_sns_topic_policy" "guardduty_findings" {
  for_each = var.guardduty_regions

  region = each.key
  arn    = aws_sns_topic.guardduty_findings[each.key].arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowGuardDutyFindingRule"
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.guardduty_findings[each.key].arn
        Condition = {
          ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_rule.guardduty_findings[each.key].arn }
        }
      }
    ]
  })
}

resource "aws_cloudwatch_event_target" "guardduty_findings" {
  for_each = var.guardduty_regions

  region = each.key
  rule   = aws_cloudwatch_event_rule.guardduty_findings[each.key].name
  arn    = aws_sns_topic.guardduty_findings[each.key].arn

  depends_on = [aws_sns_topic_policy.guardduty_findings]
}

data "aws_regions" "opt_in" {
  count = local.guardduty_slack_enabled ? 1 : 0

  filter {
    name   = "opt-in-status"
    values = ["opted-in"]
  }
}

locals {
  guardduty_slack_enabled = var.guardduty_slack != null
  guardduty_slack_regions = local.guardduty_slack_enabled ? var.guardduty_regions : []

  slack_function_region = local.guardduty_slack_enabled ? split(":", var.guardduty_slack.lambda_function_arn)[3] : null
  slack_function_name   = local.guardduty_slack_enabled ? split(":", var.guardduty_slack.lambda_function_arn)[6] : null

  # Between two Regions SNS calls as a regional principal when one of them is an opt-in Region:
  # the function's Region if that one is opt-in, else the topic's.
  # https://docs.aws.amazon.com/sns/latest/dg/sns-cross-region-delivery.html
  sns_principals = {
    for region in local.guardduty_slack_regions : region => (
      region == local.slack_function_region ? "sns.amazonaws.com" :
      contains(data.aws_regions.opt_in[0].names, local.slack_function_region) ? "sns.${local.slack_function_region}.amazonaws.com" :
      contains(data.aws_regions.opt_in[0].names, region) ? "sns.${region}.amazonaws.com" :
      "sns.amazonaws.com"
    )
  }
}

resource "aws_lambda_permission" "guardduty_findings" {
  for_each = local.guardduty_slack_regions

  region        = local.slack_function_region
  statement_id  = "AllowGuardDutySNS-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = local.slack_function_name
  principal     = local.sns_principals[each.key]
  source_arn    = aws_sns_topic.guardduty_findings[each.key].arn
}

resource "aws_sns_topic_subscription" "guardduty_findings_to_slack" {
  for_each = local.guardduty_slack_regions

  region    = each.key
  topic_arn = aws_sns_topic.guardduty_findings[each.key].arn
  protocol  = "lambda"
  endpoint  = var.guardduty_slack.lambda_function_arn

  # SNS checks the function's permission when it creates the subscription.
  depends_on = [aws_lambda_permission.guardduty_findings]
}
