mock_provider "aws" {
  override_data {
    target = data.aws_caller_identity.current
    values = {
      account_id = "123456789012"
    }
  }

  mock_resource "aws_cloudwatch_event_connection" {
    defaults = {
      arn = "arn:aws:events:eu-central-1:123456789012:connection/pipetail-cloud-health-ingest/00000000-0000-0000-0000-000000000000"
    }
  }

  mock_resource "aws_cloudwatch_event_api_destination" {
    defaults = {
      arn = "arn:aws:events:eu-central-1:123456789012:api-destination/pipetail-cloud-health-ingest/00000000-0000-0000-0000-000000000000"
    }
  }

  mock_resource "aws_cloudwatch_event_rule" {
    defaults = {
      arn = "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/pipetail-cloud-health-ingest-example"
    }
  }

  mock_resource "aws_sqs_queue" {
    defaults = {
      arn = "arn:aws:sqs:eu-central-1:123456789012:pipetail-cloud-health-ingest-dlq"
      id  = "https://sqs.eu-central-1.amazonaws.com/123456789012/pipetail-cloud-health-ingest-dlq"
      url = "https://sqs.eu-central-1.amazonaws.com/123456789012/pipetail-cloud-health-ingest-dlq"
    }
  }
}

run "forwards_health_events_through_a_scoped_role" {
  command = apply

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.this.event_pattern) == { source = ["aws.health"] }
    error_message = "The rule must match AWS Health events only."
  }

  assert {
    condition     = aws_cloudwatch_event_target.this.arn == aws_cloudwatch_event_api_destination.this.arn && aws_cloudwatch_event_target.this.role_arn == aws_iam_role.invoke.arn
    error_message = "The rule must deliver to the API destination through the module's invoke role."
  }

  assert {
    condition     = aws_cloudwatch_event_target.this.retry_policy[0].maximum_event_age_in_seconds == 3600
    error_message = "Failed deliveries must stop retrying after an hour so they reach the dead-letter queue while still current."
  }

  assert {
    condition = jsondecode(aws_iam_role.invoke.assume_role_policy).Statement[0].Condition == {
      StringEquals = { "aws:SourceAccount" = "123456789012" }
      ArnLike      = { "aws:SourceArn" = aws_cloudwatch_event_rule.this.arn }
    }
    error_message = "The invoke role must be assumable only by this account's rule, or any principal could post through the stored credential."
  }

  assert {
    condition     = jsondecode(aws_iam_role.invoke.assume_role_policy).Statement[0].Principal == { Service = "events.amazonaws.com" }
    error_message = "Only EventBridge may assume the invoke role."
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.invoke.policy).Statement == [{
      Effect   = "Allow"
      Action   = "events:InvokeApiDestination"
      Resource = aws_cloudwatch_event_api_destination.this.arn
    }]
    error_message = "The invoke role may only invoke this module's API destination."
  }
}

run "connection_carries_a_placeholder_not_the_key" {
  command = apply

  assert {
    condition     = aws_cloudwatch_event_connection.this.auth_parameters[0].api_key[0].value == "REPLACE_ME"
    error_message = "The ingest key must never reach Terraform state; the connection must carry the placeholder."
  }

  assert {
    condition     = aws_cloudwatch_event_connection.this.auth_parameters[0].api_key[0].key == "X-Pipetail-Ingest-Key"
    error_message = "The README snippet writes the key under this header name and pipetail.cloud reads it from there; change all three together."
  }

  assert {
    condition     = startswith(aws_cloudwatch_event_api_destination.this.invocation_endpoint, "https://") && aws_cloudwatch_event_api_destination.this.http_method == "POST"
    error_message = "Events must be POSTed to an https endpoint."
  }
}

run "dlq_is_encrypted_and_accepts_only_the_rule" {
  command = apply

  assert {
    condition     = aws_sqs_queue.dlq[0].sqs_managed_sse_enabled == true
    error_message = "The dead-letter queue holds event payloads and must be encrypted."
  }

  assert {
    condition     = aws_sqs_queue.dlq[0].message_retention_seconds == 1209600
    error_message = "The dead-letter queue must keep messages for the 14-day SQS maximum."
  }

  assert {
    condition = jsondecode(aws_sqs_queue_policy.dlq[0].policy).Statement == [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.dlq[0].arn
      Condition = { ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_rule.this.arn } }
    }]
    error_message = "Only this module's rule may send to the dead-letter queue."
  }

  assert {
    condition     = aws_cloudwatch_event_target.this.dead_letter_config[0].arn == aws_sqs_queue.dlq[0].arn
    error_message = "The target must send undeliverable events to the dead-letter queue."
  }

  assert {
    condition     = output.dlq_arn == aws_sqs_queue.dlq[0].arn && output.dlq_queue_url == aws_sqs_queue.dlq[0].id
    error_message = "dlq_arn and dlq_queue_url must expose the created queue."
  }
}

run "create_dlq_false_drops_the_queue" {
  command = apply

  variables {
    create_dlq = false
  }

  assert {
    condition     = length(aws_sqs_queue.dlq) == 0 && length(aws_sqs_queue_policy.dlq) == 0
    error_message = "create_dlq = false must not create the queue or its policy."
  }

  assert {
    condition     = length(aws_cloudwatch_event_target.this.dead_letter_config) == 0
    error_message = "Without a queue the target must carry no dead-letter config."
  }

  assert {
    condition     = output.dlq_arn == null && output.dlq_queue_url == null
    error_message = "The queue outputs must be null when no queue exists."
  }
}

run "rejects_a_plain_http_endpoint" {
  command = plan

  variables {
    api_endpoint = "http://example.com/ingest"
  }

  expect_failures = [var.api_endpoint]
}

run "rejects_a_name_too_long_for_the_role_prefix" {
  command = plan

  variables {
    name = "example-health-ingest-name-that-is-038"
  }

  expect_failures = [var.name]
}

run "rejects_a_target_id_with_spaces" {
  command = plan

  variables {
    target_id = "example target"
  }

  expect_failures = [var.target_id]
}

run "rejects_a_zero_rate_limit" {
  command = plan

  variables {
    invocation_rate_limit_per_second = 0
  }

  expect_failures = [var.invocation_rate_limit_per_second]
}

run "without_additional_patterns_only_the_health_rule_exists" {
  command = apply

  assert {
    condition     = length(aws_cloudwatch_event_rule.additional) == 0 && length(aws_cloudwatch_event_target.additional) == 0
    error_message = "Without additional patterns the module must create no further rule or target."
  }

  assert {
    condition     = jsondecode(aws_iam_role.invoke.assume_role_policy).Statement[0].Condition.ArnLike["aws:SourceArn"] == aws_cloudwatch_event_rule.this.arn && jsondecode(aws_sqs_queue_policy.dlq[0].policy).Statement[0].Condition.ArnEquals["aws:SourceArn"] == aws_cloudwatch_event_rule.this.arn
    error_message = "Without additional patterns both policies must keep the health rule's ARN as a plain string, or every existing instance gets a plan."
  }
}

run "additional_patterns_share_the_destination_role_and_queue" {
  command = apply

  variables {
    additional_event_patterns = {
      deletions = jsonencode({
        "detail-type" = ["AWS API Call via CloudTrail"]
        detail        = { eventName = ["DeleteBucket"] }
      })
      alarms = jsonencode({
        source        = ["aws.cloudwatch"]
        "detail-type" = ["CloudWatch Alarm State Change"]
      })
    }
  }

  override_resource {
    target = aws_cloudwatch_event_rule.this
    values = { arn = "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest" }
  }

  override_resource {
    target = aws_cloudwatch_event_rule.additional["alarms"]
    values = { arn = "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest-alarms" }
  }

  override_resource {
    target = aws_cloudwatch_event_rule.additional["deletions"]
    values = { arn = "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest-deletions" }
  }

  assert {
    condition     = { for key, rule in aws_cloudwatch_event_rule.additional : rule.name => rule.event_pattern } == { for key, pattern in var.additional_event_patterns : "pipetail-cloud-health-ingest-${key}" => pattern }
    error_message = "Each additional pattern must become one rule carrying exactly that pattern."
  }

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.this.event_pattern) == { source = ["aws.health"] }
    error_message = "Additional patterns must not change the health rule."
  }

  assert {
    condition = alltrue([
      for key, target in aws_cloudwatch_event_target.additional :
      target.rule == aws_cloudwatch_event_rule.additional[key].name &&
      target.arn == aws_cloudwatch_event_api_destination.this.arn &&
      target.role_arn == aws_iam_role.invoke.arn &&
      target.retry_policy[0].maximum_event_age_in_seconds == 3600 &&
      target.dead_letter_config[0].arn == aws_sqs_queue.dlq[0].arn
    ])
    error_message = "Every additional rule must deliver like the health rule: same destination, role, retry window and dead-letter queue."
  }

  assert {
    condition = toset(jsondecode(aws_iam_role.invoke.assume_role_policy).Statement[0].Condition.ArnLike["aws:SourceArn"]) == toset([
      "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest",
      "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest-alarms",
      "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest-deletions",
    ])
    error_message = "The invoke role must trust exactly the module's own rules."
  }

  assert {
    condition = toset(jsondecode(aws_sqs_queue_policy.dlq[0].policy).Statement[0].Condition.ArnEquals["aws:SourceArn"]) == toset([
      "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest",
      "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest-alarms",
      "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-health-ingest-deletions",
    ])
    error_message = "The dead-letter queue must accept messages from exactly the module's own rules."
  }
}

run "additional_patterns_work_without_a_queue" {
  command = apply

  variables {
    create_dlq                = false
    additional_event_patterns = { alarms = jsonencode({ source = ["aws.cloudwatch"] }) }
  }

  assert {
    condition     = length(aws_cloudwatch_event_target.additional["alarms"].dead_letter_config) == 0
    error_message = "Without a queue an additional target must carry no dead-letter config."
  }
}

run "rejects_an_additional_pattern_that_is_not_a_json_object" {
  command = plan

  variables {
    additional_event_patterns = { alarms = "aws.cloudwatch" }
  }

  expect_failures = [var.additional_event_patterns]
}

run "null_additional_patterns_count_as_none" {
  command = apply

  variables {
    additional_event_patterns = null
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.additional) == 0
    error_message = "additional_event_patterns = null must behave like an empty map."
  }
}

run "select_sets" {
  variables {
    event_sets = ["alarms", "console-login", "root-calls", "api-calls", "data-protection", "iam-calls"]
  }

  override_data {
    target = data.aws_region.current
    values = { name = "us-east-1", region = "us-east-1" }
  }

  assert {
    condition     = toset(keys(aws_cloudwatch_event_target.additional)) == var.event_sets
    error_message = "Each selected set needs a delivery target."
  }

  assert {
    condition     = alltrue([for rule in aws_cloudwatch_event_rule.additional : length(rule.event_pattern) < 2048])
    error_message = "Each pattern must fit under 2048 characters."
  }

  assert {
    condition = alltrue([for event in [
      { type = "Root", result = "Success", mfa = "Yes", match = true },
      { type = "IAMUser", result = "Failure", mfa = "Yes", match = true },
      { type = "IAMUser", result = "Success", mfa = "No", match = true },
      { type = "FederatedUser", result = "Success", mfa = null, match = true },
      { type = "AssumedRole", result = "Success", mfa = "Yes", match = false },
      ] : anytrue([for branch in jsondecode(aws_cloudwatch_event_rule.additional["console-login"].event_pattern).detail["$or"] :
        try(contains(branch.userIdentity.type, event.type), false) ||
        try(contains(branch.responseElements.ConsoleLogin, event.result), false) ||
        try(anytrue([for op in branch.additionalEventData.MFAUsed :
          event.mfa == null ? try(!op.exists, false) : try(event.mfa != op["anything-but"], false)
        ]), false)
    ]) == event.match])
    error_message = "Match root, failed and unverified sign-ins and skip SSO with MFA."
  }

  assert {
    condition = alltrue([for alarm in [
      { name = "TargetTracking-size", state = "ALARM", match = false },
      { name = "Disk", state = "OK", match = true },
      { name = "Disk", state = "ALARM", match = true },
      { name = "Disk", state = "INSUFFICIENT_DATA", match = false },
      ] : (
      !startswith(alarm.name, jsondecode(aws_cloudwatch_event_rule.additional["alarms"].event_pattern).detail.alarmName[0]["anything-but"].prefix) &&
      contains(jsondecode(aws_cloudwatch_event_rule.additional["alarms"].event_pattern).detail.state.value, alarm.state)
    ) == alarm.match])
    error_message = "Only ALARM and OK transitions outside target tracking should match."
  }

  assert {
    condition = alltrue([for key, names in {
      api-calls = ["DeleteTrail", "StopLogging", "UpdateTrail", "PutBucketPolicy", "AuthorizeSecurityGroupIngress", "StopInstances", "TerminateInstances"]
      iam-calls = [
        "CreateUser", "DeleteUser", "CreateRole", "DeleteRole", "CreateAccessKey", "DeleteAccessKey",
        "AttachUserPolicy", "AttachRolePolicy", "PutUserPolicy", "PutRolePolicy", "PutGroupPolicy",
        "AttachGroupPolicy", "AddUserToGroup", "UpdateAssumeRolePolicy", "CreatePolicyVersion",
        "SetDefaultPolicyVersion", "CreateLoginProfile", "UpdateLoginProfile", "DeactivateMFADevice",
        "CreateOpenIDConnectProvider", "CreateSAMLProvider",
      ]
      } : (
      toset(jsondecode(aws_cloudwatch_event_rule.additional[key].event_pattern).detail.eventName) == toset(names) &&
      jsondecode(aws_cloudwatch_event_rule.additional[key].event_pattern).detail.sourceIPAddress == [{ "anything-but" = "autoscaling.amazonaws.com" }]
    )])
    error_message = "API and IAM rules must exclude Auto Scaling and cover the selected calls."
  }

  assert {
    condition = toset(flatten([for branch in jsondecode(aws_cloudwatch_event_rule.additional["data-protection"].event_pattern).detail["$or"] :
      branch.eventName if length(keys(branch)) == 1
      ])) == toset([
      "DeleteSecret", "ScheduleKeyDeletion", "DisableKey", "PutKeyPolicy", "DeleteDBSnapshot", "DeleteDBClusterSnapshot",
      "ModifySnapshotAttribute", "ModifyDBSnapshotAttribute", "ModifyDBClusterSnapshotAttribute",
      "DeleteBucket", "PutBucketVersioning", "PutBucketLifecycle", "PutBucketLifecycleConfiguration",
      "DeleteRepository", "BatchDeleteImage", "DeleteCluster", "CreateAccessEntry", "UpdateAccessEntry",
      "DeleteAccessEntry", "AssociateAccessPolicy", "DisassociateAccessPolicy", "DeleteRecoveryPoint",
      "DeleteBackupVault", "UpdateRecoveryPointLifecycle", "UpdateBackupPlan",
    ])
    error_message = "Only unconditional data protection calls may match by name alone."
  }

  assert {
    condition = alltrue([for event in [
      { name = "DeleteDBCluster", error = null, match = false },
      { name = "DeleteDBCluster", error = "AccessDenied", match = true },
      { name = "DeleteDBInstance", error = "AccessDenied", match = true },
      { name = "ModifyDBCluster", protection = false, match = true },
      { name = "ModifyDBInstance", protection = true, match = false },
      { name = "ModifyDBInstance", protection = false, match = true },
      { name = "StartSession", source = "ssm.amazonaws.com", match = true },
      { name = "ResumeSession", source = "ssm.amazonaws.com", match = true },
      { name = "StartSession", source = "other.amazonaws.com", match = false },
      { name = "DeleteSnapshot", source = "ec2.amazonaws.com", via = "dlm.amazonaws.com", match = false },
      { name = "DeleteSnapshot", source = "ec2.amazonaws.com", via = null, match = true },
      { name = "UpdateClusterConfig", log = "audit", enabled = false, match = true },
      { name = "UpdateClusterConfig", log = "audit", enabled = true, match = false },
      ] : anytrue([for branch in jsondecode(aws_cloudwatch_event_rule.additional["data-protection"].event_pattern).detail["$or"] :
        contains(branch.eventName, event.name) &&
        try(contains(branch.eventSource, try(event.source, "")), true) &&
        try(branch.errorCode[0].exists == (try(event.error, null) != null), true) &&
        try(contains(branch.requestParameters.deletionProtection, try(event.protection, null)), true) &&
        try(contains(branch.requestParameters.logging.clusterLogging.types, try(event.log, "")), true) &&
        try(contains(branch.requestParameters.logging.clusterLogging.enabled, try(event.enabled, null)), true) &&
        try(anytrue([for op in branch.userIdentity.invokedBy :
          try(event.via, null) == null ? try(!op.exists, false) : try(op["anything-but"] != event.via, false)
        ]), true)
    ]) == event.match])
    error_message = "Check refused deletions, disabled protection or audit logs, SSM sessions and snapshots outside DLM."
  }
}

run "reject_unknown_set" {
  command = plan
  variables {
    event_sets = ["alarm"]
  }
  expect_failures = [var.event_sets]
}

run "reject_duplicate_key" {
  command = plan
  variables {
    event_sets                = ["alarms"]
    additional_event_patterns = { alarms = "{}" }
  }
  expect_failures = [aws_cloudwatch_event_rule.this]
}

run "reject_regional_iam" {
  command = plan
  variables {
    event_sets = ["iam-calls"]
  }
  override_data {
    target = data.aws_region.current
    values = { name = "eu-central-1", region = "eu-central-1" }
  }
  expect_failures = [aws_cloudwatch_event_rule.this, aws_cloudwatch_event_rule.additional["iam-calls"]]
}

run "root_reads_share_delivery" {
  variables {
    event_sets = ["root-read-only-calls"]
  }

  override_resource {
    target = aws_cloudwatch_event_rule.additional["root-read-only-calls"]
    values = { arn = "arn:aws:events:eu-central-1:123456789012:rule/pipetail-cloud-root-read-only-calls" }
  }

  assert {
    condition = (
      aws_cloudwatch_event_rule.additional["root-read-only-calls"].state == "ENABLED_WITH_ALL_CLOUDTRAIL_MANAGEMENT_EVENTS" &&
      jsondecode(aws_cloudwatch_event_rule.additional["root-read-only-calls"].event_pattern).detail == {
        userIdentity = { type = ["Root"] }
        readOnly     = [true]
      } &&
      aws_cloudwatch_event_target.additional["root-read-only-calls"].rule == "pipetail-cloud-root-read-only-calls" &&
      aws_cloudwatch_event_target.additional["root-read-only-calls"].role_arn == aws_iam_role.invoke.arn &&
      one(aws_cloudwatch_event_target.additional["root-read-only-calls"].dead_letter_config).arn == aws_sqs_queue.dlq[0].arn
    )
    error_message = "Root reads need the legacy rule name, management events, shared role and queue."
  }

  assert {
    condition = alltrue([for sources in [
      jsondecode(aws_iam_role.invoke.assume_role_policy).Statement[0].Condition.ArnLike["aws:SourceArn"],
      jsondecode(aws_sqs_queue_policy.dlq[0].policy).Statement[0].Condition.ArnEquals["aws:SourceArn"]
    ] : contains(sources, aws_cloudwatch_event_rule.additional["root-read-only-calls"].arn)])
    error_message = "Both policies must allow the read-only rule."
  }
}

run "existing_map_rules" {
  state_key = "map_upgrade"

  variables {
    additional_event_patterns = {
      for key in ["alarms", "console-login", "root-calls", "api-calls", "data-protection", "iam-calls"] :
      key => jsonencode({ source = ["example.service"] })
    }
  }
}

run "switch_map_keys_to_sets_in_place" {
  state_key = "map_upgrade"
  command   = plan

  variables {
    event_sets = ["alarms", "console-login", "root-calls", "api-calls", "data-protection", "iam-calls"]
  }

  override_data {
    target = data.aws_region.current
    values = { name = "us-east-1", region = "us-east-1" }
  }

  assert {
    condition = alltrue([for key in var.event_sets :
      aws_cloudwatch_event_rule.additional[key].name == "pipetail-cloud-health-ingest-${key}" &&
      aws_cloudwatch_event_target.additional[key].rule == "pipetail-cloud-health-ingest-${key}" &&
      aws_cloudwatch_event_target.additional[key].target_id == "pipetail-cloud-ingest" &&
      aws_cloudwatch_event_rule.additional[key].arn != null
    ])
    error_message = "Switching from map keys to sets must retain rule identities and target IDs."
  }
}

run "retry_failed_deliveries_on_every_target" {
  command = plan

  variables {
    event_sets                = ["alarms", "root-read-only-calls"]
    additional_event_patterns = { custom = jsonencode({ source = ["example.service"] }) }
  }

  assert {
    condition = alltrue([for target in [
      aws_cloudwatch_event_target.this,
      aws_cloudwatch_event_target.additional["alarms"],
      aws_cloudwatch_event_target.additional["root-read-only-calls"],
      aws_cloudwatch_event_target.additional["custom"],
      ] : (
      target.retry_policy[0].maximum_event_age_in_seconds == 3600 &&
      target.retry_policy[0].maximum_retry_attempts == 185
    )])
    error_message = "Every target must allow up to 185 retries within one hour."
  }
}
