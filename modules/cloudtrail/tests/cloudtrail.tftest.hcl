mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::example-cloudtrail-global-events"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:eu-west-1:123456789012:log-group:example-cloudtrail-logs"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/cloudtrail-cloudwatch"
    }
  }
}

variables {
  name_prefix = "example"
  kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:key/00000000-0000-0000-0000-000000000000"
}

run "bucket_policy_lets_only_cloudtrail_write_under_the_account_prefix" {
  command = apply

  assert {
    condition     = length([for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement : s if s.Effect == "Allow"]) == 2
    error_message = "The bucket policy must allow only the ACL check and write statements."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement :
      s.Principal == { Service = "cloudtrail.amazonaws.com" }
      if s.Effect == "Allow"
    ])
    error_message = "Every bucket policy Allow statement must grant only the CloudTrail service principal."
  }

  assert {
    condition = [for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement : [s.Action, s.Resource] if s.Effect == "Allow"] == [
      ["s3:GetBucketAcl", "arn:aws:s3:::example-cloudtrail-global-events"],
      ["s3:PutObject", "arn:aws:s3:::example-cloudtrail-global-events/AWSLogs/123456789012/*"],
    ]
    error_message = "CloudTrail may read the bucket ACL and write objects only under AWSLogs/<own account id>/."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement[1].Condition.StringEquals["s3:x-amz-acl"] == "bucket-owner-full-control"
    error_message = "CloudTrail writes must hand object ownership to the bucket owner."
  }
}

run "bucket_is_kms_encrypted_and_not_public" {
  command = apply

  assert {
    condition = alltrue([
      for r in aws_s3_bucket_server_side_encryption_configuration.cloudtrail.rule :
      r.apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms"
      && r.apply_server_side_encryption_by_default[0].kms_master_key_id == var.kms_key_arn
    ])
    error_message = "The trail bucket must default to SSE-KMS with the given key."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.cloudtrail.block_public_acls,
      aws_s3_bucket_public_access_block.cloudtrail.block_public_policy,
      aws_s3_bucket_public_access_block.cloudtrail.ignore_public_acls,
      aws_s3_bucket_public_access_block.cloudtrail.restrict_public_buckets,
    ])
    error_message = "All four public access block settings must be on for the trail bucket."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.cloudtrail.bucket == aws_s3_bucket.cloudtrail.id
    error_message = "The public access block must target the trail bucket."
  }
}

run "trail_is_multi_region_validated_encrypted_and_keeps_kms_events" {
  command = apply

  assert {
    condition     = aws_cloudtrail.main.is_multi_region_trail && aws_cloudtrail.main.enable_log_file_validation
    error_message = "The trail must cover every region and sign its log files."
  }

  assert {
    condition     = aws_cloudtrail.main.kms_key_id == var.kms_key_arn && aws_cloudwatch_log_group.cloudtrail.kms_key_id == var.kms_key_arn
    error_message = "Trail logs in S3 and in CloudWatch Logs must both be encrypted with the given key."
  }

  assert {
    condition     = !contains(flatten([for s in aws_cloudtrail.main.event_selector : s.exclude_management_event_sources]), "kms.amazonaws.com")
    error_message = "KMS management events must stay in the trail, or ScheduleKeyDeletion and PutKeyPolicy leave no record."
  }

  assert {
    condition     = aws_cloudtrail.main.cloud_watch_logs_group_arn == "arn:aws:logs:eu-west-1:123456789012:log-group:example-cloudtrail-logs:*"
    error_message = "CloudTrail rejects a log group ARN without the :* log stream suffix."
  }
}

run "delivery_role_may_only_write_to_the_trail_log_group" {
  command = apply

  assert {
    condition     = aws_iam_role.cloudtrail.name == "cloudtrail-cloudwatch"
    error_message = "Without an override the delivery role must keep its existing name, or existing trails replace the role."
  }

  assert {
    condition     = jsondecode(aws_iam_role.cloudtrail.assume_role_policy).Statement[0].Principal == { Service = "cloudtrail.amazonaws.com" }
    error_message = "Only CloudTrail may assume the log delivery role."
  }

  assert {
    condition = [for s in jsondecode(aws_iam_role_policy.cloudtrail_cloudwatch.policy).Statement : [s.Action, s.Resource]] == [
      ["logs:CreateLogStream", "arn:aws:logs:eu-west-1:123456789012:log-group:example-cloudtrail-logs:*"],
      ["logs:PutLogEvents", "arn:aws:logs:eu-west-1:123456789012:log-group:example-cloudtrail-logs:*"],
    ]
    error_message = "The delivery role may only create streams in and write events to the trail log group."
  }
}

run "delivery_role_name_can_be_set_per_instance" {
  command = apply

  variables {
    cloudwatch_role_name = "example-cloudtrail-cloudwatch"
  }

  assert {
    condition     = aws_iam_role.cloudtrail.name == "example-cloudtrail-cloudwatch"
    error_message = "IAM role names are unique per account, so a second trail in the account needs its own delivery role name."
  }

  assert {
    condition     = aws_iam_role_policy.cloudtrail_cloudwatch.role == aws_iam_role.cloudtrail.id
    error_message = "The delivery policy must stay attached to the renamed role."
  }
}

run "log_expiry_rule_matches_on_prefix_only" {
  command = apply

  assert {
    condition = alltrue([
      for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule :
      r.filter[0].prefix == "AWSLogs/" && length(r.filter[0].tag) == 0 && length(r.filter[0].and) == 0
      && r.expiration[0].days == 90
      if r.id == "log"
    ])
    error_message = "CloudTrail does not tag delivered objects, so a tag filter would make the expiry rule match nothing."
  }

  assert {
    condition     = length([for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule : r if r.id == "log"]) == 1
    error_message = "The log expiry rule must exist."
  }
}

run "bucket_policy_is_scoped_to_this_trail_and_denies_plain_http" {
  command = apply

  assert {
    condition = alltrue([
      for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement :
      try(s.Condition.StringEquals["aws:SourceArn"], null) == "arn:aws:cloudtrail:eu-west-1:123456789012:trail/${aws_cloudtrail.main.name}"
      if s.Effect == "Allow"
    ])
    error_message = "Every CloudTrail grant must carry aws:SourceArn of this trail, or any trail in any account can write into the bucket."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement :
      s.Effect == "Deny" && s.Principal == "*" && s.Action == "s3:*"
      && try(s.Condition.Bool["aws:SecureTransport"], null) == "false"
      && try(toset(s.Resource) == toset(["arn:aws:s3:::example-cloudtrail-global-events", "arn:aws:s3:::example-cloudtrail-global-events/*"]), false)
    ])
    error_message = "The bucket policy must deny every request to the bucket and its objects that does not use TLS."
  }
}

run "log_protection_is_off_by_default" {
  command = apply

  assert {
    condition = (
      length(aws_s3_bucket_versioning.cloudtrail) == 0
      && length(aws_s3_bucket_object_lock_configuration.cloudtrail) == 0
      && length(aws_cloudwatch_event_rule.tamper) == 0
      && output.tamper_alarm_rule_arn == null
    )
    error_message = "Versioning, Object Lock and the tamper alarm must stay off unless asked for."
  }

  assert {
    condition     = [for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement : s.Sid] == ["AWSCloudTrailAclCheck", "AWSCloudTrailWrite", "DenyInsecureTransport"]
    error_message = "The default bucket policy must not gain a statement, or an update changes existing buckets."
  }

  assert {
    condition = (
      [for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule : r.id] == ["all", "log"]
      && alltrue([for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule : length(r.noncurrent_version_expiration) == 0])
    )
    error_message = "The default lifecycle rules must not change on an unversioned bucket."
  }
}

run "object_lock_versions_the_bucket_and_delays_the_expiry" {
  command = apply

  variables {
    object_lock_retention_days = 365
  }

  assert {
    condition     = aws_s3_bucket_versioning.cloudtrail[0].versioning_configuration[0].status == "Enabled"
    error_message = "S3 rejects Object Lock on an unversioned bucket, so the lock must turn versioning on."
  }

  assert {
    condition = (
      aws_s3_bucket_object_lock_configuration.cloudtrail[0].rule[0].default_retention[0].days == 365
      && aws_s3_bucket_object_lock_configuration.cloudtrail[0].rule[0].default_retention[0].mode == "GOVERNANCE"
    )
    error_message = "The lock must use the given days and default to GOVERNANCE, which an administrator can still bypass."
  }

  assert {
    condition     = one([for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule : r.expiration[0].days if r.id == "log"]) == 365
    error_message = "Log files must not expire before their lock ends."
  }

  assert {
    condition     = one([for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule : r.noncurrent_version_expiration[0].noncurrent_days if r.id == "log"]) == 365
    error_message = "A log file that somebody deletes must stay restorable for as long as log files are kept, and an expired one must leave the bucket in the end."
  }

  assert {
    condition     = one([for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule : r.expiration[0].expired_object_delete_marker if r.id == "expired-delete-markers"])
    error_message = "Delete markers with no version behind them must be removed."
  }
}

run "compliance_mode_can_be_chosen" {
  command = apply

  variables {
    object_lock_retention_days = 30
    object_lock_mode           = "COMPLIANCE"
  }

  assert {
    condition     = aws_s3_bucket_object_lock_configuration.cloudtrail[0].rule[0].default_retention[0].mode == "COMPLIANCE"
    error_message = "object_lock_mode must reach the bucket."
  }

  assert {
    condition     = one([for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule : r.expiration[0].days if r.id == "log"]) == 90
    error_message = "A lock shorter than log_expiration_days must not shorten the expiry."
  }
}

run "log_files_can_be_kept_forever" {
  command = apply

  variables {
    versioning_enabled  = true
    log_expiration_days = null
  }

  assert {
    condition = alltrue([
      for r in aws_s3_bucket_lifecycle_configuration.cloudtrail.rule :
      length(r.expiration) == 0 && length(r.noncurrent_version_expiration) == 0
    ])
    error_message = "With log_expiration_days = null no rule may delete a log file or an old version of one."
  }

  assert {
    condition     = length(aws_s3_bucket_versioning.cloudtrail) == 1 && length(aws_s3_bucket_object_lock_configuration.cloudtrail) == 0
    error_message = "versioning_enabled must version the bucket without locking it."
  }
}

run "log_deletion_can_be_denied_to_everybody" {
  command = apply

  variables {
    deny_log_deletion = true
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement :
      s.Effect == "Deny" && s.Principal == "*" && !can(s.Condition)
      && try(toset(s.Action) == toset(["s3:BypassGovernanceRetention", "s3:DeleteBucket", "s3:DeleteObject", "s3:DeleteObjectVersion"]), false)
      && toset(s.Resource) == toset(["arn:aws:s3:::example-cloudtrail-global-events", "arn:aws:s3:::example-cloudtrail-global-events/*"])
    ])
    error_message = "deny_log_deletion must deny deletes of the bucket, its objects and their versions to every principal without a condition."
  }

  assert {
    condition     = length([for s in jsondecode(aws_s3_bucket_policy.cloudtrail.policy).Statement : s if s.Effect == "Allow"]) == 2
    error_message = "CloudTrail must keep its two grants."
  }

  assert {
    condition     = try(aws_s3_bucket_versioning.cloudtrail[0].versioning_configuration[0].status, null) == "Enabled"
    error_message = "deny_log_deletion must version the bucket, or a PutObject over a log file erases it without a delete."
  }

  assert {
    condition     = length(aws_s3_bucket_object_lock_configuration.cloudtrail) == 0
    error_message = "deny_log_deletion must not turn on Object Lock, which cannot be turned off again."
  }
}

run "tamper_alarm_reports_trail_and_bucket_changes" {
  command = apply

  variables {
    tamper_alarm_targets = {
      security = "arn:aws:sns:eu-west-1:123456789012:security"
    }
  }

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.tamper[0].event_pattern)["detail-type"] == ["AWS API Call via CloudTrail"]
    error_message = "The rule must match API calls recorded by CloudTrail."
  }

  assert {
    condition = (
      jsondecode(aws_cloudwatch_event_rule.tamper[0].event_pattern)["$or"][0].source == ["aws.cloudtrail"]
      && toset(jsondecode(aws_cloudwatch_event_rule.tamper[0].event_pattern)["$or"][0].detail.eventName) == toset(["DeleteTrail", "PutEventSelectors", "StopLogging", "UpdateTrail"])
    )
    error_message = "Stopping, deleting, updating or narrowing a trail must raise the alarm."
  }

  assert {
    condition = (
      jsondecode(aws_cloudwatch_event_rule.tamper[0].event_pattern)["$or"][1].detail.requestParameters.bucketName == [aws_s3_bucket.cloudtrail.id]
      && length(setsubtract(
        ["DeleteBucketPolicy", "PutBucketLifecycle", "PutBucketObjectLockConfiguration", "PutBucketPolicy", "PutBucketVersioning"],
        jsondecode(aws_cloudwatch_event_rule.tamper[0].event_pattern)["$or"][1].detail.eventName
      )) == 0
    )
    error_message = "A change to the policy, lock, versioning or lifecycle of this trail's bucket, and of no other bucket, must raise the alarm."
  }

  assert {
    condition     = aws_cloudwatch_event_target.tamper["security"].arn == "arn:aws:sns:eu-west-1:123456789012:security"
    error_message = "The alarm must go to the given target."
  }

  assert {
    condition     = output.tamper_alarm_rule_arn == aws_cloudwatch_event_rule.tamper[0].arn
    error_message = "The caller needs the rule ARN to let the rule publish to the target."
  }
}

run "rejects_an_expiry_under_90_days_and_an_unknown_lock_mode" {
  command = plan

  variables {
    log_expiration_days        = 89
    object_lock_mode           = "NONE"
    object_lock_retention_days = 0
  }

  expect_failures = [
    var.log_expiration_days,
    var.object_lock_mode,
    var.object_lock_retention_days,
  ]
}
