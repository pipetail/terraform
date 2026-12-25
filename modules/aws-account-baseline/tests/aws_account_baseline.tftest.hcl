mock_provider "aws" {
  mock_resource "aws_sns_topic" {
    defaults = {
      arn = "arn:aws:sns:eu-west-1:123456789012:guardduty-findings"
    }
  }

  mock_resource "aws_cloudwatch_event_rule" {
    defaults = {
      arn = "arn:aws:events:eu-west-1:123456789012:rule/guardduty-findings"
    }
  }

  override_data {
    target = data.aws_regions.enabled
    values = {
      names = ["eu-west-1", "us-east-1", "eu-south-1"]
    }
  }

  override_data {
    target = data.aws_regions.opt_in
    values = {
      names = ["eu-south-1", "eu-south-2"]
    }
  }

  mock_data "aws_vpcs" {
    defaults = {
      ids = ["vpc-00000000000000000"]
    }
  }
}

run "defaults_create_nothing" {
  command = apply

  assert {
    condition = alltrue([
      length(aws_ebs_encryption_by_default.this) == 0,
      length(aws_ebs_snapshot_block_public_access.this) == 0,
      length(aws_ec2_instance_metadata_defaults.this) == 0,
      length(aws_default_security_group.default_vpc) == 0,
      length(aws_s3_account_public_access_block.this) == 0,
      length(aws_accessanalyzer_analyzer.this) == 0,
      length(aws_iam_account_password_policy.this) == 0,
      length(aws_guardduty_detector.this) == 0,
      length(aws_guardduty_detector_feature.this) == 0,
      length(aws_cloudwatch_event_rule.guardduty_findings) == 0,
      length(aws_sns_topic.guardduty_findings) == 0,
      length(aws_lambda_permission.guardduty_findings) == 0,
      length(aws_sns_topic_subscription.guardduty_findings_to_slack) == 0,
    ])
    error_message = "Every control must be off until its own switch turns it on."
  }
}

run "regional_controls_cover_every_enabled_region" {
  command = apply

  variables {
    ebs_encryption_enabled             = true
    ebs_snapshot_public_access_blocked = true
    imdsv2_required                    = true
    default_security_groups_closed     = true
    access_analyzer_enabled            = true
  }

  assert {
    condition = alltrue([
      for keys in [
        keys(aws_ebs_encryption_by_default.this),
        keys(aws_ebs_snapshot_block_public_access.this),
        keys(aws_ec2_instance_metadata_defaults.this),
        keys(aws_default_security_group.default_vpc),
        keys(aws_accessanalyzer_analyzer.this),
      ] : toset(keys) == toset(["eu-west-1", "us-east-1", "eu-south-1"])
    ])
    error_message = "Without var.regions each regional control must cover every enabled Region."
  }

  assert {
    condition = alltrue(flatten([
      [for region, r in aws_ebs_encryption_by_default.this : r.region == region && r.enabled],
      [for region, r in aws_ebs_snapshot_block_public_access.this : r.region == region && r.state == "block-all-sharing"],
      [for region, r in aws_ec2_instance_metadata_defaults.this : r.region == region && r.http_tokens == "required"],
      [for region, r in aws_accessanalyzer_analyzer.this : r.region == region && r.type == "ACCOUNT" && r.analyzer_name == "account"],
    ]))
    error_message = "Each regional control must be set in its own Region, with the analyzer of the free external access type."
  }

  assert {
    condition = alltrue([
      for region, group in aws_default_security_group.default_vpc :
      group.region == region && group.vpc_id == "vpc-00000000000000000" && length(group.ingress) == 0 && length(group.egress) == 0
    ])
    error_message = "The default security group of the default VPC must have no rules."
  }

  assert {
    condition     = length(aws_guardduty_detector.this) == 0
    error_message = "GuardDuty costs money, so var.regions must not turn it on."
  }
}

run "regions_limits_the_regional_controls" {
  command = apply

  variables {
    regions                = ["eu-west-1"]
    ebs_encryption_enabled = true
  }

  assert {
    condition     = keys(aws_ebs_encryption_by_default.this) == ["eu-west-1"] && output.regions == toset(["eu-west-1"])
    error_message = "With var.regions set, only those Regions may be touched."
  }

  assert {
    condition     = length(data.aws_regions.enabled) == 0
    error_message = "The enabled Regions must not be read when var.regions is set."
  }

  assert {
    condition     = length(aws_ec2_instance_metadata_defaults.this) == 0 && length(aws_accessanalyzer_analyzer.this) == 0
    error_message = "One switch must not turn on another control."
  }
}

run "region_without_a_default_vpc_is_skipped" {
  command = apply

  override_data {
    target = data.aws_vpcs.default
    values = {
      ids = []
    }
  }

  variables {
    regions                        = ["eu-west-1"]
    default_security_groups_closed = true
  }

  assert {
    condition     = length(aws_default_security_group.default_vpc) == 0
    error_message = "A Region whose default VPC was deleted has no default group to close."
  }
}

run "hop_limit_is_set_only_on_request" {
  command = apply

  variables {
    regions         = ["eu-west-1"]
    imdsv2_required = true
    imds_hop_limit  = 1
  }

  assert {
    condition     = aws_ec2_instance_metadata_defaults.this["eu-west-1"].http_put_response_hop_limit == 1
    error_message = "imds_hop_limit must reach the account default."
  }
}

run "s3_block_turns_on_all_four_settings" {
  command = apply

  variables {
    s3_public_access_blocked = true
  }

  assert {
    condition = alltrue([
      aws_s3_account_public_access_block.this[0].block_public_acls,
      aws_s3_account_public_access_block.this[0].block_public_policy,
      aws_s3_account_public_access_block.this[0].ignore_public_acls,
      aws_s3_account_public_access_block.this[0].restrict_public_buckets,
    ])
    error_message = "All four account-wide S3 settings must be on."
  }
}

run "password_policy_fields_can_be_set_one_by_one" {
  command = plan

  variables {
    password_policy_enabled = true
    password_policy         = { max_age_days = 180 }
  }

  assert {
    condition     = aws_iam_account_password_policy.this[0].max_password_age == 180
    error_message = "max_age_days must reach the policy when it is set."
  }

  assert {
    condition     = var.password_policy.minimum_length == 14 && aws_iam_account_password_policy.this[0].minimum_password_length == 14 && aws_iam_account_password_policy.this[0].password_reuse_prevention == 24
    error_message = "Setting one field must keep the defaults of the others."
  }
}

run "password_policy_does_not_expire_passwords_by_default" {
  command = apply

  variables {
    password_policy_enabled = true
  }

  assert {
    condition     = var.password_policy.max_age_days == null
    error_message = "Passwords must not expire unless the caller asks for it."
  }

  assert {
    condition = alltrue([
      aws_iam_account_password_policy.this[0].require_lowercase_characters,
      aws_iam_account_password_policy.this[0].require_uppercase_characters,
      aws_iam_account_password_policy.this[0].require_numbers,
      aws_iam_account_password_policy.this[0].require_symbols,
      aws_iam_account_password_policy.this[0].allow_users_to_change_password,
    ])
    error_message = "All character classes are required, and users must be able to change their own password."
  }
}

run "guardduty_turns_every_paid_feature_off_by_default" {
  command = apply

  variables {
    guardduty_regions = ["eu-west-1", "us-east-1"]
  }

  assert {
    condition     = alltrue([for region, d in aws_guardduty_detector.this : d.region == region && d.enable]) && length(aws_guardduty_detector.this) == 2
    error_message = "Each GuardDuty Region needs one enabled detector of its own."
  }

  assert {
    condition = toset([for f in aws_guardduty_detector_feature.this : f.name if f.region == "eu-west-1"]) == toset([
      "S3_DATA_EVENTS", "EKS_AUDIT_LOGS", "EBS_MALWARE_PROTECTION", "RDS_LOGIN_EVENTS", "LAMBDA_NETWORK_LOGS", "RUNTIME_MONITORING", "AI_PROTECTION",
    ])
    error_message = "A paid feature that is not declared is turned on by CreateDetector, so all must be declared."
  }

  assert {
    condition     = alltrue([for f in aws_guardduty_detector_feature.this : f.status == "DISABLED"])
    error_message = "No paid feature may be on unless guardduty_features names it."
  }

  assert {
    condition     = length(aws_lambda_permission.guardduty_findings) == 0 && length(aws_sns_topic_subscription.guardduty_findings_to_slack) == 0
    error_message = "Without guardduty_slack no function may be called."
  }
}

run "guardduty_features_and_options_are_opt_in" {
  command = apply

  variables {
    guardduty_regions         = ["eu-west-1"]
    guardduty_features        = ["RDS_LOGIN_EVENTS", "RUNTIME_MONITORING"]
    guardduty_feature_options = ["EKS_ADDON_MANAGEMENT"]
  }

  assert {
    condition     = toset([for f in aws_guardduty_detector_feature.this : f.name if f.status == "ENABLED"]) == toset(["RDS_LOGIN_EVENTS", "RUNTIME_MONITORING"])
    error_message = "Exactly the named features must be on."
  }

  assert {
    condition = { for c in aws_guardduty_detector_feature.this["eu-west-1/RUNTIME_MONITORING"].additional_configuration : c.name => c.status } == {
      EC2_AGENT_MANAGEMENT         = "DISABLED"
      ECS_FARGATE_AGENT_MANAGEMENT = "DISABLED"
      EKS_ADDON_MANAGEMENT         = "ENABLED"
    }
    error_message = "Only the named agent management may be on."
  }

  assert {
    condition     = { for c in aws_guardduty_detector_feature.this["eu-west-1/RDS_LOGIN_EVENTS"].additional_configuration : c.name => c.status } == { RDS_DATA_RISK = "DISABLED" }
    error_message = "RDS_LOGIN_EVENTS must not turn on the more expensive RDS_DATA_RISK."
  }
}

run "unsupported_feature_is_left_out_of_its_region_only" {
  command = apply

  variables {
    guardduty_regions              = ["eu-west-1", "eu-south-1"]
    guardduty_features             = ["AI_PROTECTION"]
    guardduty_unsupported_features = { eu-south-1 = ["AI_PROTECTION"] }
  }

  assert {
    condition     = !contains(keys(aws_guardduty_detector_feature.this), "eu-south-1/AI_PROTECTION") && length(aws_guardduty_detector_feature.this) == 13
    error_message = "Only the refused feature of that Region may be left out."
  }

  assert {
    condition     = aws_guardduty_detector_feature.this["eu-west-1/AI_PROTECTION"].status == "ENABLED"
    error_message = "The feature must stay on in the other Regions."
  }
}

run "suspended_detector_stays" {
  command = apply

  variables {
    guardduty_regions           = ["eu-west-1", "us-east-1"]
    guardduty_suspended_regions = ["us-east-1"]
  }

  assert {
    condition     = aws_guardduty_detector.this["eu-west-1"].enable && !aws_guardduty_detector.this["us-east-1"].enable
    error_message = "A suspended Region keeps its detector, disabled, because deleting it deletes the findings."
  }
}

run "findings_reach_sns_from_medium_severity" {
  command = apply

  variables {
    guardduty_regions = ["eu-west-1"]
  }

  assert {
    condition = jsondecode(aws_cloudwatch_event_rule.guardduty_findings["eu-west-1"].event_pattern) == {
      source        = ["aws.guardduty"]
      "detail-type" = ["GuardDuty Finding"]
      detail        = { severity = [{ numeric = [">=", 4] }] }
    }
    error_message = "The rule must match GuardDuty findings of severity 4 and higher."
  }

  assert {
    condition     = aws_cloudwatch_event_target.guardduty_findings["eu-west-1"].arn == aws_sns_topic.guardduty_findings["eu-west-1"].arn
    error_message = "The rule must publish to the topic of its Region."
  }

  assert {
    condition = [for s in jsondecode(aws_sns_topic_policy.guardduty_findings["eu-west-1"].policy).Statement : [s.Principal, s.Action, s.Condition]] == [[
      { Service = "events.amazonaws.com" },
      "sns:Publish",
      { ArnEquals = { "aws:SourceArn" = "arn:aws:events:eu-west-1:123456789012:rule/guardduty-findings" } },
    ]]
    error_message = "Only the findings rule may publish to the topic."
  }
}

run "slack_function_is_called_with_the_principal_of_each_region" {
  command = apply

  variables {
    guardduty_regions = ["eu-west-1", "us-east-1", "eu-south-1"]
    guardduty_slack   = { lambda_function_arn = "arn:aws:lambda:eu-west-1:123456789012:function:example-events" }
  }

  assert {
    condition = { for region, p in aws_lambda_permission.guardduty_findings : region => p.principal } == {
      eu-west-1  = "sns.amazonaws.com"
      us-east-1  = "sns.amazonaws.com"
      eu-south-1 = "sns.eu-south-1.amazonaws.com"
    }
    error_message = "SNS in an opt-in Region calls a function in a default Region as the principal of the topic's Region."
  }

  assert {
    condition = alltrue([
      for p in aws_lambda_permission.guardduty_findings :
      p.region == "eu-west-1" && p.function_name == "example-events" && p.source_arn == "arn:aws:sns:eu-west-1:123456789012:guardduty-findings"
    ])
    error_message = "The permission belongs to the function's Region and must be limited to the findings topic."
  }

  assert {
    condition = alltrue([
      for region, s in aws_sns_topic_subscription.guardduty_findings_to_slack :
      s.region == region && s.protocol == "lambda" && s.endpoint == "arn:aws:lambda:eu-west-1:123456789012:function:example-events"
    ])
    error_message = "Each topic must subscribe the function from its own Region."
  }
}

run "slack_function_in_an_opt_in_region" {
  command = apply

  variables {
    guardduty_regions = ["eu-west-1", "eu-south-1", "eu-south-2"]
    guardduty_slack   = { lambda_function_arn = "arn:aws:lambda:eu-south-1:123456789012:function:example-events" }
  }

  assert {
    condition = { for region, p in aws_lambda_permission.guardduty_findings : region => p.principal } == {
      eu-west-1  = "sns.eu-south-1.amazonaws.com"
      eu-south-1 = "sns.amazonaws.com"
      eu-south-2 = "sns.eu-south-1.amazonaws.com"
    }
    error_message = "A function in an opt-in Region is called as the principal of its own Region from every other Region."
  }
}

run "unknown_feature_is_rejected" {
  command = plan

  variables {
    guardduty_regions  = ["eu-west-1"]
    guardduty_features = ["S3_LOGS"]
  }

  expect_failures = [var.guardduty_features]
}

run "unknown_option_is_rejected" {
  command = plan

  variables {
    guardduty_regions         = ["eu-west-1"]
    guardduty_feature_options = ["AGENT"]
  }

  expect_failures = [var.guardduty_feature_options]
}

run "option_without_its_feature_is_rejected" {
  command = plan

  variables {
    guardduty_regions         = ["eu-west-1"]
    guardduty_features        = ["S3_DATA_EVENTS"]
    guardduty_feature_options = ["RDS_DATA_RISK"]
  }

  expect_failures = [aws_guardduty_detector.this]
}

run "suspending_an_unlisted_region_is_rejected" {
  command = plan

  variables {
    guardduty_regions           = ["eu-west-1"]
    guardduty_suspended_regions = ["us-east-1"]
  }

  expect_failures = [aws_guardduty_detector.this]
}

run "empty_regions_is_rejected" {
  command = plan

  variables {
    regions = []
  }

  expect_failures = [var.regions]
}

run "hop_limit_out_of_range_is_rejected" {
  command = plan

  variables {
    imds_hop_limit = 65
  }

  expect_failures = [var.imds_hop_limit]
}
