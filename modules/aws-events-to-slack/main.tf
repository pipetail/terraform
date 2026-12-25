data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id    = data.aws_caller_identity.current.account_id
  check_regions = var.regions == "" ? [data.aws_region.current.region] : distinct([for region in split(",", var.regions) : trimspace(region)])
  region_condition = {
    StringEquals = { "aws:RequestedRegion" = local.check_regions }
  }
  topic_prefix = "arn:aws:sns:${data.aws_region.current.region}:${local.account_id}"
  publishers = merge(
    { "${local.name}-error-alerts" = ["cloudwatch.amazonaws.com"] },
    local.create_global ? { (local.names.budgets_topic) = ["budgets.amazonaws.com", "costalerts.amazonaws.com"] } : {},
    var.rds_monitoring_enabled ? { (local.names.db_monitoring_topic) = ["events.rds.amazonaws.com"] } : {}
  )

  name          = var.name
  create_global = var.create_account_global_resources

  names = {
    daily_check_rule      = coalesce(var.resource_names.daily_check_rule, "${var.name}-daily-check")
    health_rule           = coalesce(var.resource_names.health_rule, "${var.name}-health")
    budgets_topic         = coalesce(var.resource_names.budgets_topic, "${var.name}-budgets")
    db_monitoring_topic   = coalesce(var.resource_names.db_monitoring_topic, "${var.name}-db-monitoring")
    anomaly_monitor       = coalesce(var.resource_names.anomaly_monitor, "${var.name}-cost-anomaly")
    anomaly_subscription  = coalesce(var.resource_names.anomaly_subscription, "${var.name}-cost-anomaly")
    cloudtrail_api_rule   = coalesce(var.resource_names.cloudtrail_api_rule, "${var.name}-cloudtrail-api-calls")
    cloudtrail_login_rule = coalesce(var.resource_names.cloudtrail_login_rule, "${var.name}-cloudtrail-console-login")
  }

  cloudtrail_forward_regions = var.cloudtrail_enabled ? setsubtract(var.cloudtrail_forward_regions, [data.aws_region.current.region]) : toset([])
  default_bus_arn            = "arn:aws:events:${data.aws_region.current.region}:${local.account_id}:event-bus/default"

  release_tag = "aws-events-to-slack-v${var.lambda_version}"
  zip_url     = "https://github.com/pipetail/terraform/releases/download/${local.release_tag}/aws-events-to-slack-${var.lambda_version}.zip"
  zip_path    = "${path.module}/.artifacts/aws-events-to-slack-${var.lambda_version}.zip"
  cloudtrail_event_names = [
    "DeleteTrail",
    "StopLogging",
    "UpdateTrail",
    "CreateUser",
    "DeleteUser",
    "CreateRole",
    "DeleteRole",
    "CreateAccessKey",
    "DeleteAccessKey",
    "AttachUserPolicy",
    "AttachRolePolicy",
    "PutBucketPolicy",
    "AuthorizeSecurityGroupIngress",
    "StopInstances",
    "TerminateInstances",
  ]

  cloudtrail_extended_events = var.cloudtrail_enabled && var.cloudtrail_extended_events_enabled

  cloudtrail_iam_event_names = [
    "AddUserToGroup",
    "AttachGroupPolicy",
    "CreateLoginProfile",
    "CreateOpenIDConnectProvider",
    "CreatePolicyVersion",
    "CreateSAMLProvider",
    "DeactivateMFADevice",
    "EnableMFADevice",
    "PutGroupPolicy",
    "PutRolePolicy",
    "PutUserPolicy",
    "SetDefaultPolicyVersion",
    "UpdateAssumeRolePolicy",
    "UpdateLoginProfile",
  ]

  cloudtrail_data_event_names = [
    "PutEventSelectors",
    "DisableKey",
    "PutKeyPolicy",
    "ScheduleKeyDeletion",
    "DeleteDBCluster",
    "DeleteDBClusterSnapshot",
    "DeleteDBInstance",
    "DeleteDBSnapshot",
    "DeleteSnapshot",
    "ModifyDBClusterSnapshotAttribute",
    "ModifyDBSnapshotAttribute",
    "ModifySnapshotAttribute",
    "DeleteBackupPlan",
    "DeleteBackupSelection",
    "DeleteBackupVault",
    "DeleteRecoveryPoint",
    "PutBackupVaultAccessPolicy",
    "DeleteSecret",
    "DeleteBucket",
    "DeleteBucketLifecycle",
    "DeleteBucketPolicy",
    "DeleteBucketPublicAccessBlock",
    "PutBucketLifecycle",
    "PutBucketObjectLockConfiguration",
    "PutBucketPublicAccessBlock",
    "PutBucketVersioning",
  ]
}

# Fetch the published Lambda package from the GitHub release, keyed on version so
# it is re-downloaded only when var.lambda_version changes.
resource "null_resource" "lambda_package" {
  triggers = {
    version = var.lambda_version
  }

  provisioner "local-exec" {
    command = "mkdir -p '${dirname(local.zip_path)}' && curl -fsSL -o '${local.zip_path}' '${local.zip_url}'"
  }
}

# The release also publishes the base64-encoded SHA256 of the zip. Reading it over
# HTTP gives source_code_hash a real value at plan time, so the function updates on
# a version bump without needing the zip present on disk during plan.
data "http" "lambda_package_hash" {
  url = "${local.zip_url}.b64sha256"
}

resource "aws_iam_role" "lambda" {
  name = local.name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "lambda.amazonaws.com" }
      }
    ]
  })
}

resource "aws_iam_role_policy" "lambda" {
  #checkov:skip=CKV_AWS_355:Read-only Describe/List actions span multiple services and are not resource-scopable
  name = "${local.name}-policy"
  role = aws_iam_role.lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid      = "ReadSlackSecret"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = var.slack_webhook_secret_arn
      },
      {
        Sid    = "Logs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "${aws_cloudwatch_log_group.lambda.arn}:*"
      }
      ], var.slack_webhook_kms_key_arn == null ? [] : [
      {
        Sid      = "DecryptSlackSecret"
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = var.slack_webhook_kms_key_arn
        Condition = {
          StringEquals = {
            "kms:EncryptionContext:SecretARN" = var.slack_webhook_secret_arn
          }
        }
      }
      ], [for statement in [
        {
          Sid       = "RegionalInventory"
          Effect    = "Allow"
          Action    = ["acm:ListCertificates", "eks:ListClusters", "eks:DescribeClusterVersions", "ec2:DescribeVolumes", "ec2:DescribeSnapshots", "ec2:DescribeImages", "ec2:DescribeInstances", "rds:DescribePendingMaintenanceActions", "rds:DescribeDBClusters", "rds:DescribeDBInstances", "rds:DescribeDBMajorEngineVersions", "elasticache:DescribeUpdateActions"]
          Resource  = "*"
          Condition = local.region_condition
        },
        {
          Sid       = "ReadCertificates"
          Effect    = "Allow"
          Action    = ["acm:DescribeCertificate"]
          Resource  = "arn:aws:acm:*:${local.account_id}:certificate/*"
          Condition = local.region_condition
        },
        {
          Sid       = "ReadClusters"
          Effect    = "Allow"
          Action    = ["eks:DescribeCluster"]
          Resource  = "arn:aws:eks:*:${local.account_id}:cluster/*"
          Condition = local.region_condition
        },
        {
          Sid    = "ReadCaches"
          Effect = "Allow"
          Action = ["elasticache:DescribeCacheClusters", "elasticache:DescribeReplicationGroups"]
          Resource = [
            "arn:aws:elasticache:*:${local.account_id}:cluster:*",
            "arn:aws:elasticache:*:${local.account_id}:replicationgroup:*",
          ]
          Condition = local.region_condition
        },
        {
          Sid      = "ReadOwnLog"
          Effect   = "Allow"
          Action   = ["logs:FilterLogEvents"]
          Resource = "${aws_cloudwatch_log_group.lambda.arn}:*"
        },
        {
          Sid      = "ReadSavingsPlans"
          Effect   = "Allow"
          Action   = ["savingsplans:DescribeSavingsPlans"]
          Resource = "arn:aws:savingsplans::${local.account_id}:savingsplan/*"
        },
        {
          Sid      = "ListUsers"
          Effect   = "Allow"
          Action   = ["iam:ListUsers"]
          Resource = "*"
        },
        {
          Sid      = "ReadAccessKeys"
          Effect   = "Allow"
          Action   = ["iam:ListAccessKeys"]
          Resource = "arn:aws:iam::${local.account_id}:user/*"
        },
        {
          # A budget alert omits one of actual or forecast spend, so the handler fetches the missing amount.
          Sid      = "ReadBudgets"
          Effect   = "Allow"
          Action   = ["budgets:ViewBudget"]
          Resource = "arn:aws:budgets::${data.aws_caller_identity.current.account_id}:budget/*"
        }
    ] : statement if local.create_global])
  })
}

resource "aws_cloudwatch_log_group" "lambda" {
  #checkov:skip=CKV_AWS_158:CloudWatch log group encryption with CMK not required for operational notifications
  #checkov:skip=CKV_AWS_338:Retention is configured via var.log_retention_days; 1-year minimum not required for operational notifications
  name              = "/aws/lambda/${local.name}"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "this" {
  #checkov:skip=CKV_AWS_115:Reserved concurrency not required for low-volume event forwarding
  #checkov:skip=CKV_AWS_116:DLQ not required; failures alarm via CloudWatch and SNS
  #checkov:skip=CKV_AWS_117:VPC access not required; the function only calls public AWS APIs
  #checkov:skip=CKV_AWS_50:X-Ray tracing not required for this notification utility function
  #checkov:skip=CKV_AWS_173:Lambda configuration contains only nonsecret settings protected by default encryption.
  #checkov:skip=CKV_AWS_272:Code signing not required for this internal utility function
  function_name = local.name
  description   = "Forward AWS events, maintenance alerts, and budget notifications to Slack"
  role          = aws_iam_role.lambda.arn
  handler       = "index.handler"
  runtime       = "nodejs26.x"
  architectures = ["arm64"]
  timeout       = var.timeout

  filename         = local.zip_path
  source_code_hash = chomp(data.http.lambda_package_hash.response_body)

  environment {
    variables = {
      SLACK_SECRET_ARN                = var.slack_webhook_secret_arn
      SLACK_WEBHOOK_SECRET_KEY        = var.slack_webhook_secret_key
      SLACK_CHANNEL                   = var.slack_channel
      AWS_ACCOUNT_NAME                = var.account_name
      AWS_ACCOUNT_ID                  = data.aws_caller_identity.current.account_id
      AWS_REGIONS                     = var.regions
      ACCESS_KEY_WARNING_DAYS         = tostring(var.access_key_warning_days)
      CLOUDTRAIL_IGNORED_EVENTS       = ""
      RDS_MAINTENANCE_IGNORED_ACTIONS = join(",", var.rds_maintenance_ignored_actions)
      THRESHOLDS_URL                  = var.thresholds_url
    }
  }

  # Marker tags the pipetail.cloud portal reads (Lambda ListTags) to identify this install and
  # surface its version + enabled features on the Alerts pillar, without enumerating the module's
  # EventBridge rules / SNS topics per region.
  tags = {
    Module            = "aws-events-to-slack"
    ModuleVersion     = var.lambda_version
    FeatureCloudtrail = tostring(var.cloudtrail_enabled)
    FeatureRds        = tostring(var.rds_monitoring_enabled)
    FeatureGlobal     = tostring(var.create_account_global_resources)
  }

  depends_on = [
    aws_iam_role_policy.lambda,
    null_resource.lambda_package,
    aws_cloudwatch_log_group.lambda,
  ]
}

resource "aws_cloudwatch_event_rule" "daily_check" {
  count               = local.create_global ? 1 : 0
  name                = local.names.daily_check_rule
  description         = "Daily check for pending maintenance, EOL warnings, and resource hygiene"
  schedule_expression = var.daily_check_schedule
}

resource "aws_cloudwatch_event_target" "daily_check" {
  count = local.create_global ? 1 : 0
  rule  = aws_cloudwatch_event_rule.daily_check[0].name
  arn   = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "eventbridge_daily_check" {
  count         = local.create_global ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "events.amazonaws.com"
  statement_id  = "AllowDailyCheckEventBridge"
  source_arn    = aws_cloudwatch_event_rule.daily_check[0].arn
}

resource "aws_cloudwatch_event_rule" "health_events" {
  name        = local.names.health_rule
  description = "Capture AWS Health events"

  event_pattern = jsonencode(merge(
    {
      source = ["aws.health"]
    },
    length(var.health_detail_types) > 0 ? {
      "detail-type" = var.health_detail_types
    } : {},
    length(var.health_event_categories) > 0 ? {
      detail = { eventTypeCategory = var.health_event_categories }
    } : {}
  ))
}

resource "aws_cloudwatch_event_target" "health_events" {
  rule = aws_cloudwatch_event_rule.health_events.name
  arn  = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "eventbridge_health" {
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "events.amazonaws.com"
  statement_id  = "AllowHealthEventBridge"
  source_arn    = aws_cloudwatch_event_rule.health_events.arn
}

resource "aws_cloudwatch_event_rule" "backup_failures" {
  count       = var.backup_failures_enabled ? 1 : 0
  name        = "${local.name}-backup-failures"
  description = "Capture AWS Backup jobs that made no recovery point"

  event_pattern = jsonencode({
    source      = ["aws.backup"]
    detail-type = ["Backup Job State Change", "Copy Job State Change"]
    detail = {
      state = ["FAILED", "ABORTED", "EXPIRED"]
    }
  })

  lifecycle {
    precondition {
      condition     = tonumber(split(".", var.lambda_version)[1]) >= 3
      error_message = "backup_failures_enabled needs lambda_version 2.3.0 or newer. An older package drops the events."
    }
  }
}

resource "aws_cloudwatch_event_target" "backup_failures" {
  count = var.backup_failures_enabled ? 1 : 0
  rule  = aws_cloudwatch_event_rule.backup_failures[0].name
  arn   = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "eventbridge_backup_failures" {
  count         = var.backup_failures_enabled ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "events.amazonaws.com"
  statement_id  = "AllowBackupFailuresEventBridge"
  source_arn    = aws_cloudwatch_event_rule.backup_failures[0].arn
}

resource "aws_kms_key" "notifications" {
  description         = "SNS notification topics for ${local.name}"
  enable_key_rotation = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdministration"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "AllowSNS"
        Effect    = "Allow"
        Principal = { Service = "sns.amazonaws.com" }
        Action    = ["kms:GenerateDataKey*", "kms:Decrypt"]
        Resource  = "*"
        Condition = {
          StringEquals = {
            "kms:EncryptionContext:aws:sns:topicArn" = [for topic in keys(local.publishers) : "${local.topic_prefix}:${topic}"]
          }
        }
      },
      {
        Sid       = "AllowPublishers"
        Effect    = "Allow"
        Principal = { Service = distinct(flatten(values(local.publishers))) }
        Action    = ["kms:GenerateDataKey*", "kms:Decrypt"]
        Resource  = "*"
        Condition = {
          StringEquals = { "aws:SourceAccount" = local.account_id }
        }
      }
    ]
  })
}

resource "aws_kms_alias" "notifications" {
  name          = "alias/${local.name}-notifications"
  target_key_id = aws_kms_key.notifications.key_id
}

resource "aws_sns_topic" "budgets" {
  kms_master_key_id = aws_kms_key.notifications.arn
  count             = local.create_global ? 1 : 0
  name              = local.names.budgets_topic
}

resource "aws_sns_topic_policy" "budgets" {
  count = local.create_global ? 1 : 0
  arn   = aws_sns_topic.budgets[0].arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowBudgetsPublish"
        Effect = "Allow"
        Principal = {
          Service = "budgets.amazonaws.com"
        }
        Action   = "sns:Publish"
        Resource = aws_sns_topic.budgets[0].arn
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
        }
      },
      {
        Sid    = "AllowCostAnomalyPublish"
        Effect = "Allow"
        Principal = {
          Service = "costalerts.amazonaws.com"
        }
        Action   = "sns:Publish"
        Resource = aws_sns_topic.budgets[0].arn
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
        }
      }
    ]
  })
}

resource "aws_ce_anomaly_monitor" "cost" {
  count             = local.create_global ? 1 : 0
  name              = local.names.anomaly_monitor
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"
}

resource "aws_ce_anomaly_subscription" "cost" {
  count = local.create_global ? 1 : 0
  name  = local.names.anomaly_subscription

  monitor_arn_list = [aws_ce_anomaly_monitor.cost[0].arn]

  frequency = "IMMEDIATE"

  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      values        = [var.anomaly_threshold]
      match_options = ["GREATER_THAN_OR_EQUAL"]
    }
  }

  subscriber {
    type    = "SNS"
    address = aws_sns_topic.budgets[0].arn
  }
}

resource "aws_sns_topic_subscription" "budget_alerts_to_lambda" {
  count     = local.create_global ? 1 : 0
  topic_arn = aws_sns_topic.budgets[0].arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "sns_budget_alerts" {
  count         = local.create_global ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "sns.amazonaws.com"
  statement_id  = "AllowBudgetAlertsSNS"
  source_arn    = aws_sns_topic.budgets[0].arn
}

resource "aws_sns_topic" "lambda_alerts" {
  kms_master_key_id = aws_kms_key.notifications.arn
  name              = "${local.name}-error-alerts"
}

resource "aws_sns_topic_subscription" "lambda_alerts_email" {
  for_each  = toset(var.notification_emails)
  topic_arn = aws_sns_topic.lambda_alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  alarm_name          = "${local.name}-errors"
  alarm_description   = "Fires when ${local.name} Lambda has any errors in a 24h period"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  statistic           = "Sum"
  period              = 86400
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    FunctionName = aws_lambda_function.this.function_name
  }
  alarm_actions = [aws_sns_topic.lambda_alerts.arn]
}

resource "aws_sns_topic" "db_monitoring" {
  kms_master_key_id = aws_kms_key.notifications.arn
  count             = var.rds_monitoring_enabled ? 1 : 0
  name              = local.names.db_monitoring_topic
}

resource "aws_sns_topic_subscription" "db_monitoring_to_lambda" {
  count     = var.rds_monitoring_enabled ? 1 : 0
  topic_arn = aws_sns_topic.db_monitoring[0].arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "sns_db_monitoring" {
  count         = var.rds_monitoring_enabled ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "sns.amazonaws.com"
  statement_id  = "AllowDBMonitoringSNS"
  source_arn    = aws_sns_topic.db_monitoring[0].arn
}

resource "aws_cloudwatch_event_rule" "cloudtrail_api_calls" {
  count       = var.cloudtrail_enabled ? 1 : 0
  name        = local.names.cloudtrail_api_rule
  description = "Capture security-relevant CloudTrail API calls"

  event_pattern = jsonencode({
    detail-type = ["AWS API Call via CloudTrail"]
    detail = {
      eventName       = local.cloudtrail_event_names
      sourceIPAddress = [{ "anything-but" = "autoscaling.amazonaws.com" }]
    }
  })
}

resource "aws_cloudwatch_event_target" "cloudtrail_api_calls" {
  count = var.cloudtrail_enabled ? 1 : 0
  rule  = aws_cloudwatch_event_rule.cloudtrail_api_calls[0].name
  arn   = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "eventbridge_cloudtrail_api" {
  count         = var.cloudtrail_enabled ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "events.amazonaws.com"
  statement_id  = "AllowCloudTrailApiEventBridge"
  source_arn    = aws_cloudwatch_event_rule.cloudtrail_api_calls[0].arn
}

resource "aws_cloudwatch_event_rule" "cloudtrail_extended_events" {
  count       = local.cloudtrail_extended_events ? 1 : 0
  name        = "${local.name}-cloudtrail-extended"
  description = "Capture CloudTrail calls that change identities or weaken data, keys, backups and the trail"

  event_pattern = jsonencode({
    detail-type = ["AWS API Call via CloudTrail"]
    detail = {
      sourceIPAddress = [{ "anything-but" = "autoscaling.amazonaws.com" }]
      "$or" = [
        {
          eventName = concat(local.cloudtrail_iam_event_names, local.cloudtrail_data_event_names)
        },
        {
          eventName         = ["ModifyDBCluster", "ModifyDBInstance"]
          requestParameters = { deletionProtection = [false] }
        },
      ]
    }
  })
}

resource "aws_cloudwatch_event_target" "cloudtrail_extended_events" {
  count = local.cloudtrail_extended_events ? 1 : 0
  rule  = aws_cloudwatch_event_rule.cloudtrail_extended_events[0].name
  arn   = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "eventbridge_cloudtrail_extended" {
  count         = local.cloudtrail_extended_events ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "events.amazonaws.com"
  statement_id  = "AllowCloudTrailExtendedEventBridge"
  source_arn    = aws_cloudwatch_event_rule.cloudtrail_extended_events[0].arn
}

resource "aws_cloudwatch_event_rule" "cloudtrail_console_login" {
  count       = var.cloudtrail_enabled ? 1 : 0
  name        = local.names.cloudtrail_login_rule
  description = "Capture AWS Console login events"

  event_pattern = jsonencode({
    detail-type = ["AWS Console Sign In via CloudTrail"]
    detail = {
      eventName = ["ConsoleLogin"]
    }
  })
}

resource "aws_cloudwatch_event_target" "cloudtrail_console_login" {
  count = var.cloudtrail_enabled ? 1 : 0
  rule  = aws_cloudwatch_event_rule.cloudtrail_console_login[0].name
  arn   = aws_lambda_function.this.arn
}

resource "aws_lambda_permission" "eventbridge_cloudtrail_login" {
  count         = var.cloudtrail_enabled ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "events.amazonaws.com"
  statement_id  = "AllowCloudTrailLoginEventBridge"
  source_arn    = aws_cloudwatch_event_rule.cloudtrail_console_login[0].arn
}

resource "aws_cloudwatch_event_rule" "cloudtrail_forward" {
  for_each = local.cloudtrail_forward_regions

  region      = each.value
  name        = "${local.name}-cloudtrail-forward"
  description = "Forward IAM calls and console logins to ${data.aws_region.current.region}"

  event_pattern = jsonencode({
    # Without this, two instances that forward to each other would loop.
    region = [each.value]
    "$or" = [
      {
        detail-type = ["AWS API Call via CloudTrail"]
        source      = ["aws.iam"]
        detail      = { eventName = concat(local.cloudtrail_event_names, local.cloudtrail_extended_events ? local.cloudtrail_iam_event_names : []) }
      },
      {
        detail-type = ["AWS Console Sign In via CloudTrail"]
        detail      = { eventName = ["ConsoleLogin"] }
      },
    ]
  })
}

resource "aws_cloudwatch_event_target" "cloudtrail_forward" {
  for_each = local.cloudtrail_forward_regions

  region   = each.value
  rule     = aws_cloudwatch_event_rule.cloudtrail_forward[each.value].name
  arn      = local.default_bus_arn
  role_arn = aws_iam_role.cloudtrail_forward[0].arn

  depends_on = [aws_iam_role_policy.cloudtrail_forward]
}

resource "aws_iam_role" "cloudtrail_forward" {
  count = length(local.cloudtrail_forward_regions) > 0 ? 1 : 0

  name = "${local.name}-cloudtrail-forward"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "events.amazonaws.com" }
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = local.account_id
            "aws:SourceArn"     = [for region in local.cloudtrail_forward_regions : "arn:aws:events:${region}:${local.account_id}:rule/${local.name}-cloudtrail-forward"]
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "cloudtrail_forward" {
  count = length(local.cloudtrail_forward_regions) > 0 ? 1 : 0

  name = "put-events"
  role = aws_iam_role.cloudtrail_forward[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "events:PutEvents"
        Resource = local.default_bus_arn
      }
    ]
  })
}
