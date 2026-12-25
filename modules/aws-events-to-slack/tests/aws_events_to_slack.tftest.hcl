# Every run is a plan: the local-exec provisioner on null_resource.lambda_package
# still runs under a mocked provider on apply, and would curl the GitHub release.
mock_provider "null" {}

mock_provider "http" {
  override_during = plan

  override_data {
    target = data.http.lambda_package_hash
    values = {
      response_body = "Ym9ndXMtYnV0LXN0YWJsZS1zaGEyNTYtb2YtdGhlLXppcA==\n"
      status_code   = 200
    }
  }
}

mock_provider "aws" {
  override_during = plan

  override_data {
    target = data.aws_caller_identity.current
    values = {
      account_id = "123456789012"
    }
  }

  override_data {
    target = data.aws_region.current
    values = { region = "eu-central-1" }
  }

  mock_resource "aws_kms_key" {
    defaults = {
      arn = "arn:aws:kms:eu-central-1:123456789012:key/00000000-0000-0000-0000-000000000001"
    }
  }

  mock_resource "aws_lambda_function" {
    defaults = {
      arn = "arn:aws:lambda:eu-central-1:123456789012:function:aws-events-to-slack"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/aws-events-to-slack"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:eu-central-1:123456789012:log-group:/aws/lambda/aws-events-to-slack"
    }
  }

  mock_resource "aws_cloudwatch_event_rule" {
    defaults = {
      arn = "arn:aws:events:eu-central-1:123456789012:rule/aws-events-to-slack"
    }
  }

  mock_resource "aws_sns_topic" {
    defaults = {
      arn = "arn:aws:sns:eu-central-1:123456789012:aws-events-to-slack"
    }
  }

  mock_resource "aws_ce_anomaly_monitor" {
    defaults = {
      arn = "arn:aws:ce::123456789012:anomalymonitor/00000000-0000-0000-0000-000000000000"
    }
  }
}

override_resource {
  target          = aws_sns_topic.budgets
  override_during = plan
  values = {
    arn = "arn:aws:sns:eu-central-1:123456789012:aws-events-to-slack-budgets"
  }
}

override_resource {
  target          = aws_sns_topic.db_monitoring
  override_during = plan
  values = {
    arn = "arn:aws:sns:eu-central-1:123456789012:aws-events-to-slack-db-monitoring"
  }
}

variables {
  lambda_version           = "2.0.0"
  account_name             = "example-account"
  regions                  = "eu-central-1"
  slack_channel            = "C0123456789"
  slack_webhook_secret_arn = "arn:aws:secretsmanager:eu-central-1:123456789012:secret:example-slack-AbCdEf"
}

run "deploys_the_pinned_release_package" {
  command = plan

  assert {
    condition     = data.http.lambda_package_hash.url == "https://github.com/pipetail/terraform/releases/download/aws-events-to-slack-v2.0.0/aws-events-to-slack-2.0.0.zip.b64sha256"
    error_message = "The package hash must be read from the release asset of lambda_version."
  }

  assert {
    condition     = aws_lambda_function.this.source_code_hash == "Ym9ndXMtYnV0LXN0YWJsZS1zaGEyNTYtb2YtdGhlLXppcA=="
    error_message = "source_code_hash must be the published hash with the trailing newline stripped, or every plan shows a diff."
  }

  assert {
    condition     = endswith(aws_lambda_function.this.filename, "/.artifacts/aws-events-to-slack-2.0.0.zip")
    error_message = "The function must deploy the zip downloaded for lambda_version."
  }

  assert {
    condition     = aws_lambda_function.this.runtime == "nodejs26.x" && aws_lambda_function.this.architectures == tolist(["arm64"])
    error_message = "The function must run on nodejs26.x on arm64, the runtime the release package is built and tested on."
  }

  assert {
    condition     = null_resource.lambda_package.triggers.version == "2.0.0"
    error_message = "The download must be keyed on lambda_version so a bump fetches the new package."
  }

  assert {
    condition = alltrue([
      lookup(aws_lambda_function.this.environment[0].variables, "SLACK_SECRET_ARN", "") == var.slack_webhook_secret_arn,
      lookup(aws_lambda_function.this.environment[0].variables, "SLACK_WEBHOOK_SECRET_KEY", "") == "WEBHOOK_URL",
      !contains(keys(aws_lambda_function.this.environment[0].variables), "SLACK_WEBHOOK_URL"),
      !contains(keys(aws_lambda_function.this.environment[0].variables), "SLACK_BOT_TOKEN"),
    ])
    error_message = "Only the secret ARN and webhook field name may reach the environment."
  }

  assert {
    condition = [for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s if contains(s.Action, "secretsmanager:GetSecretValue") || contains(s.Action, "kms:Decrypt")] == [{
      Sid      = "ReadSlackSecret"
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = var.slack_webhook_secret_arn
    }]
    error_message = "The default role must read only the named secret without a KMS grant."
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables.AWS_ACCOUNT_ID == "123456789012"
    error_message = "AWS_ACCOUNT_ID must be the deploying account. The Lambda runtime does not set it, and notifications without an account id in the payload show \"Unknown\"."
  }

  assert {
    condition     = aws_lambda_function.this.tags.ModuleVersion == "2.0.0" && aws_lambda_function.this.tags.FeatureGlobal == "true"
    error_message = "The marker tags the portal reads must report the deployed version and enabled features."
  }
}

run "lambda_role_is_read_only_outside_its_log_group" {
  command = plan

  assert {
    condition     = jsondecode(aws_iam_role.lambda.assume_role_policy).Statement[0].Principal == { Service = "lambda.amazonaws.com" }
    error_message = "Only Lambda may assume the function role."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s.Resource == "${aws_cloudwatch_log_group.lambda.arn}:*"
      if contains(["Logs", "ReadOwnLog"], s.Sid)
    ])
    error_message = "Log access must be scoped to the function's own log group."
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s.Action if s.Sid == "ReadOwnLog"] == [["logs:FilterLogEvents"]]
    error_message = "The function must be able to look up the errors it has already reported."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s
      if s.Sid == "ReadBudgets"
      ] == [{
        Sid      = "ReadBudgets"
        Effect   = "Allow"
        Action   = ["budgets:ViewBudget"]
        Resource = "arn:aws:budgets::123456789012:budget/*"
    }]
    error_message = "The function may only view the budgets of its own account."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : [
        for a in s.Action : can(regex("^(Describe|List)", split(":", a)[1]))
      ] if s.Resource == "*"
    ]))
    error_message = "Every action granted on Resource \"*\" must be a Describe or List call."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_sns_topic_policy.budgets[0].policy).Statement : s.Condition.StringEquals["aws:SourceAccount"] == "123456789012"
    ])
    error_message = "Budgets and Cost Anomaly Detection may publish only on behalf of this account."
  }
}

run "global_resources_by_default_and_health_feed_filter" {
  command = plan

  assert {
    condition = alltrue([
      length(aws_cloudwatch_event_rule.daily_check) == 1,
      length(aws_sns_topic.budgets) == 1,
      length(aws_ce_anomaly_monitor.cost) == 1,
      length(aws_ce_anomaly_subscription.cost) == 1,
    ])
    error_message = "The account-global resources must be created by default."
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.cloudtrail_api_calls) == 0 && length(aws_sns_topic.db_monitoring) == 0
    error_message = "CloudTrail and RDS forwarding must be off by default."
  }

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.health_events.event_pattern) == { source = ["aws.health"], "detail-type" = ["AWS Health Event"] }
    error_message = "By default the health rule must match the standard AWS Health feed."
  }

  assert {
    condition     = output.sns_topic_arn == aws_sns_topic.budgets[0].arn && output.db_monitoring_sns_topic_arn == null
    error_message = "sns_topic_arn must expose the budgets topic and db_monitoring_sns_topic_arn must be null."
  }
}

run "secondary_region_instance_skips_global_resources" {
  command = plan

  variables {
    name                            = "secondary"
    create_account_global_resources = false
    health_detail_types             = []
    health_event_categories         = ["issue", "scheduledChange"]
  }

  assert {
    condition = alltrue([
      length(aws_cloudwatch_event_rule.daily_check) == 0,
      length(aws_sns_topic.budgets) == 0,
      length(aws_ce_anomaly_monitor.cost) == 0,
      length(aws_lambda_permission.sns_budget_alerts) == 0,
    ])
    error_message = "create_account_global_resources = false must skip the daily check, budgets topic and anomaly monitor."
  }

  assert {
    condition     = aws_kms_alias.notifications.name == "alias/secondary-notifications" && aws_kms_alias.notifications.target_key_id == aws_kms_key.notifications.key_id
    error_message = "The key alias must identify this module instance."
  }

  assert {
    condition     = one([for s in jsondecode(aws_kms_key.notifications.policy).Statement : s.Principal.Service if s.Sid == "AllowPublishers"]) == ["cloudwatch.amazonaws.com"]
    error_message = "Disabled publishers must have no key permissions."
  }

  assert {
    condition     = toset([for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s.Sid]) == toset(["Logs", "ReadSlackSecret"])
    error_message = "Secondary instances must have no scheduled check permissions."
  }

  assert {
    condition     = output.sns_topic_arn == null
    error_message = "sns_topic_arn must be null without the budgets topic."
  }

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.health_events.event_pattern) == { source = ["aws.health"], detail = { eventTypeCategory = ["issue", "scheduledChange"] } }
    error_message = "An empty health_detail_types must drop the detail-type condition and categories must filter eventTypeCategory."
  }

  assert {
    condition     = length([for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s if s.Sid == "ReadBudgets"]) == 0
    error_message = "Without the budgets topic the function must not be granted budget reads."
  }
}

run "optional_sources_and_name_overrides" {
  command = plan

  assert {
    condition = alltrue([
      for id in [aws_sns_topic.budgets[0].kms_master_key_id, aws_sns_topic.lambda_alerts.kms_master_key_id, aws_sns_topic.db_monitoring[0].kms_master_key_id] :
      id == "arn:aws:kms:eu-central-1:123456789012:key/00000000-0000-0000-0000-000000000001"
    ])
    error_message = "All three notification topics must use the module key."
  }

  variables {
    cloudtrail_enabled       = true
    rds_monitoring_enabled   = true
    slack_webhook_secret_key = "ROTATED_URL"
    resource_names = {
      budgets_topic = "legacy-budgets"
    }
  }

  assert {
    condition = aws_kms_key.notifications.enable_key_rotation && toset(one([
      for s in jsondecode(aws_kms_key.notifications.policy).Statement :
      s.Condition.StringEquals["kms:EncryptionContext:aws:sns:topicArn"]
      if try(s.Principal.Service == "sns.amazonaws.com", false)
      ])) == toset([
      "arn:aws:sns:eu-central-1:123456789012:legacy-budgets",
      "arn:aws:sns:eu-central-1:123456789012:aws-events-to-slack-error-alerts",
      "arn:aws:sns:eu-central-1:123456789012:aws-events-to-slack-db-monitoring",
    ])
    error_message = "SNS key access must follow enabled topics and name overrides."
  }

  assert {
    condition = toset(one([
      for s in jsondecode(aws_kms_key.notifications.policy).Statement : s.Principal.Service
      if try(s.Condition == { StringEquals = { "aws:SourceAccount" = "123456789012" } } && s.Action == ["kms:GenerateDataKey*", "kms:Decrypt"], false)
    ])) == toset(["cloudwatch.amazonaws.com", "budgets.amazonaws.com", "costalerts.amazonaws.com", "events.rds.amazonaws.com"])
    error_message = "Service publishers must use an account condition without an SNS encryption context."
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.cloudtrail_api_calls) == 1 && length(aws_cloudwatch_event_rule.cloudtrail_console_login) == 1
    error_message = "cloudtrail_enabled must create both CloudTrail rules."
  }

  assert {
    condition     = contains(jsondecode(aws_cloudwatch_event_rule.cloudtrail_api_calls[0].event_pattern).detail.eventName, "StopLogging")
    error_message = "The CloudTrail rule must catch attempts to stop logging."
  }

  assert {
    condition     = output.db_monitoring_sns_topic_arn == aws_sns_topic.db_monitoring[0].arn && length(aws_lambda_permission.sns_db_monitoring) == 1
    error_message = "rds_monitoring_enabled must create the topic and let it invoke the function."
  }

  assert {
    condition     = aws_sns_topic.budgets[0].name == "legacy-budgets" && aws_sns_topic.lambda_alerts.name == "aws-events-to-slack-error-alerts"
    error_message = "resource_names must override only the named resource and leave the others on the var.name prefix."
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables.SLACK_WEBHOOK_SECRET_KEY == "ROTATED_URL"
    error_message = "slack_webhook_secret_key must select which secret key holds the webhook URL."
  }
}

run "reports_every_rds_maintenance_action_by_default" {
  command = plan

  assert {
    condition     = aws_lambda_function.this.environment[0].variables.RDS_MAINTENANCE_IGNORED_ACTIONS == ""
    error_message = "With no ignored action types, the daily check must report every RDS maintenance action."
  }
}

run "passes_ignored_rds_maintenance_actions_to_the_lambda" {
  command = plan

  variables {
    rds_maintenance_ignored_actions = ["os-upgrade", "hardware-maintenance"]
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables.RDS_MAINTENANCE_IGNORED_ACTIONS == "os-upgrade,hardware-maintenance"
    error_message = "The ignored action types must reach the Lambda as one comma-separated value."
  }
}

run "rejects_an_ignored_action_that_would_split_the_list" {
  command = plan

  variables {
    rds_maintenance_ignored_actions = ["os-upgrade,system-update"]
  }

  expect_failures = [var.rds_maintenance_ignored_actions]
}

run "decrypts_only_the_slack_secret" {
  command = plan

  variables {
    slack_webhook_kms_key_arn = "arn:aws:kms:eu-central-1:123456789012:key/00000000-0000-0000-0000-000000000000"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s if s.Sid == "DecryptSlackSecret"] == [{
      Sid      = "DecryptSlackSecret"
      Effect   = "Allow"
      Action   = ["kms:Decrypt"]
      Resource = var.slack_webhook_kms_key_arn
      Condition = {
        StringEquals = {
          "kms:EncryptionContext:SecretARN" = var.slack_webhook_secret_arn
        }
      }
    }]
    error_message = "Decryption must require both the specified key and the secret ARN."
  }
}

run "rejects_partial_secret_arn" {
  command = plan

  variables {
    slack_webhook_secret_arn = "arn:aws:secretsmanager:eu-central-1:123456789012:secret:example"
  }

  expect_failures = [var.slack_webhook_secret_arn]
}

run "rejects_legacy_lambda_package" {
  command = plan

  variables {
    lambda_version = "1.12.2"
  }

  expect_failures = [var.lambda_version]
}

run "rejects_unverified_package_major" {
  command = plan

  variables {
    lambda_version = "3.0.0"
  }

  expect_failures = [var.lambda_version]
}

run "global_policy_fits_role_limit" {
  command = plan

  variables {
    regions                   = "af-south-1,ap-east-1,ap-east-2,ap-northeast-1,ap-northeast-2,ap-northeast-3,ap-south-1,ap-south-2,ap-southeast-1,ap-southeast-2,ap-southeast-3,ap-southeast-4,ap-southeast-5,ap-southeast-6,ap-southeast-7,ca-central-1,ca-west-1,eu-central-1,eu-central-2,eu-north-1,eu-south-1,eu-south-2,eu-west-1,eu-west-2,eu-west-3,il-central-1,me-central-1,me-south-1,mx-central-1,sa-east-1,us-east-1,us-east-2,us-west-1,us-west-2"
    slack_webhook_secret_arn  = format("arn:aws:secretsmanager:eu-central-1:123456789012:secret:%s-AbCdEf", join("", [for i in range(512) : "x"]))
    slack_webhook_kms_key_arn = "arn:aws:kms:eu-central-1:123456789012:key/00000000-0000-0000-0000-000000000000"
  }

  assert {
    condition     = length(aws_iam_role_policy.lambda.policy) <= 10240
    error_message = "A global instance with a long secret name and customer managed key must fit the role policy limit."
  }
}

run "regional_checks_follow_configured_regions" {
  command = plan

  variables {
    regions = "eu-central-1, eu-west-1"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s.Action if s.Resource == "*"] == [
      ["acm:ListCertificates", "eks:ListClusters", "eks:DescribeClusterVersions", "ec2:DescribeVolumes", "ec2:DescribeSnapshots", "ec2:DescribeImages", "ec2:DescribeInstances", "rds:DescribePendingMaintenanceActions", "rds:DescribeDBClusters", "rds:DescribeDBInstances", "rds:DescribeDBMajorEngineVersions", "elasticache:DescribeUpdateActions"],
      ["iam:ListUsers"]
    ]
    error_message = "Only the unfiltered inventory calls may use a wildcard."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement :
      s.Condition.StringEquals["aws:RequestedRegion"] == ["eu-central-1", "eu-west-1"]
      if contains(["RegionalInventory", "ReadCertificates", "ReadClusters", "ReadCaches"], s.Sid)
    ])
    error_message = "Every regional check must be restricted to the configured regions."
  }

  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.lambda.policy).Statement : s.Sid => s.Resource
      if contains(["ReadCertificates", "ReadClusters", "ReadCaches"], s.Sid)
      } == {
      ReadCertificates = "arn:aws:acm:*:123456789012:certificate/*"
      ReadClusters     = "arn:aws:eks:*:123456789012:cluster/*"
      ReadCaches       = ["arn:aws:elasticache:*:123456789012:cluster:*", "arn:aws:elasticache:*:123456789012:replicationgroup:*"]
    }
    error_message = "Resource ARNs must retain the account and resource types without expanding each region."
  }
}

run "forwards_no_events_by_default" {
  command = plan

  variables {
    cloudtrail_enabled = true
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.cloudtrail_forward) == 0 && length(aws_iam_role.cloudtrail_forward) == 0
    error_message = "Without cloudtrail_forward_regions the module must create nothing in another region."
  }
}

run "forwards_iam_calls_and_logins_from_other_regions" {
  command = plan

  variables {
    cloudtrail_enabled         = true
    cloudtrail_forward_regions = ["us-east-1", "us-east-2", "eu-central-1"]
  }

  assert {
    condition     = { for key, rule in aws_cloudwatch_event_rule.cloudtrail_forward : key => rule.region } == { "us-east-1" = "us-east-1", "us-east-2" = "us-east-2" }
    error_message = "Each other region needs its own rule. The module's region must have none, or its events would arrive twice."
  }

  assert {
    condition     = alltrue([for key, target in aws_cloudwatch_event_target.cloudtrail_forward : target.region == key && target.arn == "arn:aws:events:eu-central-1:123456789012:event-bus/default"])
    error_message = "Every rule must send to the default bus of the module's region, where the CloudTrail rules match."
  }

  assert {
    condition = jsondecode(aws_cloudwatch_event_rule.cloudtrail_forward["us-east-1"].event_pattern) == {
      region = ["us-east-1"]
      "$or" = [
        {
          "detail-type" = ["AWS API Call via CloudTrail"]
          source        = ["aws.iam"]
          detail        = { eventName = jsondecode(aws_cloudwatch_event_rule.cloudtrail_api_calls[0].event_pattern).detail.eventName }
        },
        {
          "detail-type" = ["AWS Console Sign In via CloudTrail"]
          detail        = { eventName = ["ConsoleLogin"] }
        },
      ]
    }
    error_message = "The rule must forward only the region's own IAM calls and logins, and the same calls that the API rule reports."
  }

  assert {
    condition = jsondecode(aws_iam_role.cloudtrail_forward[0].assume_role_policy).Statement[0].Condition.StringEquals == {
      "aws:SourceAccount" = "123456789012"
      "aws:SourceArn" = [
        "arn:aws:events:us-east-1:123456789012:rule/aws-events-to-slack-cloudtrail-forward",
        "arn:aws:events:us-east-2:123456789012:rule/aws-events-to-slack-cloudtrail-forward",
      ]
    }
    error_message = "Only the forwarding rules may assume the role."
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.cloudtrail_forward[0].policy).Statement == [{
      Effect   = "Allow"
      Action   = "events:PutEvents"
      Resource = "arn:aws:events:eu-central-1:123456789012:event-bus/default"
    }]
    error_message = "The role may only put events on the default bus of the module's region."
  }
}

run "forwards_nothing_without_cloudtrail" {
  command = plan

  variables {
    cloudtrail_forward_regions = ["us-east-1"]
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.cloudtrail_forward) == 0
    error_message = "Without cloudtrail_enabled no rule matches the forwarded events, so nothing may be forwarded."
  }
}

run "reports_no_extended_events_by_default" {
  command = plan

  variables {
    cloudtrail_enabled         = true
    cloudtrail_forward_regions = ["us-east-1"]
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.cloudtrail_extended_events) == 0 && !strcontains(aws_cloudwatch_event_rule.cloudtrail_forward["us-east-1"].event_pattern, "UpdateAssumeRolePolicy")
    error_message = "Without cloudtrail_extended_events_enabled the module must report and forward no further calls."
  }
}

run "reports_extended_events" {
  command = plan

  variables {
    cloudtrail_enabled                 = true
    cloudtrail_extended_events_enabled = true
    cloudtrail_forward_regions         = ["us-east-1"]
  }

  assert {
    condition = length(setsubtract(
      ["UpdateAssumeRolePolicy", "DeactivateMFADevice", "PutEventSelectors", "ScheduleKeyDeletion", "DisableKey", "PutKeyPolicy", "ModifySnapshotAttribute", "ModifyDBSnapshotAttribute", "DeleteRecoveryPoint", "DeleteDBCluster", "DeleteSnapshot", "DeleteBucketPolicy", "DeleteBucketPublicAccessBlock", "PutBucketPublicAccessBlock"],
      jsondecode(aws_cloudwatch_event_rule.cloudtrail_extended_events[0].event_pattern).detail["$or"][0].eventName,
    )) == 0
    error_message = "The rule must catch changes of role trust, MFA, trail, keys, snapshots, backups, databases and buckets."
  }

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.cloudtrail_extended_events[0].event_pattern).detail["$or"][1] == { eventName = ["ModifyDBCluster", "ModifyDBInstance"], requestParameters = { deletionProtection = [false] } }
    error_message = "A database change must be reported only when it removes the deletion protection."
  }

  assert {
    condition = length(setintersection(
      jsondecode(aws_cloudwatch_event_rule.cloudtrail_extended_events[0].event_pattern).detail["$or"][0].eventName,
      jsondecode(aws_cloudwatch_event_rule.cloudtrail_api_calls[0].event_pattern).detail.eventName,
    )) == 0
    error_message = "A call in both rules would be posted twice."
  }

  assert {
    condition     = length(setsubtract(["UpdateAssumeRolePolicy", "CreateAccessKey"], jsondecode(aws_cloudwatch_event_rule.cloudtrail_forward["us-east-1"].event_pattern)["$or"][0].detail.eventName)) == 0
    error_message = "The forwarding rule must send the IAM calls of both rules."
  }

  assert {
    condition = alltrue([
      for pattern in [
        aws_cloudwatch_event_rule.cloudtrail_extended_events[0].event_pattern,
        aws_cloudwatch_event_rule.cloudtrail_forward["us-east-1"].event_pattern,
      ] : length(pattern) <= 2048
    ])
    error_message = "EventBridge rejects an event pattern longer than 2048 characters."
  }
}

run "reports_no_extended_events_without_cloudtrail" {
  command = plan

  variables {
    cloudtrail_extended_events_enabled = true
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.cloudtrail_extended_events) == 0
    error_message = "cloudtrail_enabled must stay the switch for every CloudTrail rule."
  }
}

run "no_backup_rule_by_default" {
  command = plan

  assert {
    condition     = length(aws_cloudwatch_event_rule.backup_failures) == 0
    error_message = "AWS Backup messages must be opt-in."
  }
}

run "backup_failures_reach_the_function" {
  command = plan

  variables {
    backup_failures_enabled = true
    lambda_version          = "2.3.0"
  }

  assert {
    condition = jsondecode(aws_cloudwatch_event_rule.backup_failures[0].event_pattern) == {
      source        = ["aws.backup"]
      "detail-type" = ["Backup Job State Change", "Copy Job State Change"]
      detail        = { state = ["FAILED", "ABORTED", "EXPIRED"] }
    }
    error_message = "The rule must match only jobs that made no recovery point, or every backup posts a message."
  }

  assert {
    condition     = aws_cloudwatch_event_target.backup_failures[0].arn == aws_lambda_function.this.arn && aws_lambda_permission.eventbridge_backup_failures[0].source_arn == aws_cloudwatch_event_rule.backup_failures[0].arn
    error_message = "The rule must be allowed to invoke the function."
  }
}

run "backup_failures_need_a_package_with_the_handler" {
  command = plan

  variables {
    backup_failures_enabled = true
    lambda_version          = "2.2.0"
  }

  expect_failures = [aws_cloudwatch_event_rule.backup_failures]
}
