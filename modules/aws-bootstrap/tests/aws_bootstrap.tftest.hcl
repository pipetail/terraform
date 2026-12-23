mock_provider "aws" {
  # The s3-bucket module merges these documents through source_policy_documents,
  # which rejects the random strings the mock provider generates by default.
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  name_prefix = "example"
  region      = "eu-west-1"
}

run "state_bucket_is_versioned_and_has_a_bucket_policy" {
  command = apply

  assert {
    condition     = output.state_bucket == "example-tf-state-eu-west-1"
    error_message = "The state bucket must be named <name_prefix>-<bucket_purpose>-<region>, the name documented for the backend block."
  }

  assert {
    condition     = module.terraform_state.aws_s3_bucket_versioning_status == "Enabled"
    error_message = "State bucket versioning must be enabled, it is the only way to recover an overwritten state file."
  }

  assert {
    condition     = module.terraform_state.s3_bucket_policy != ""
    error_message = "The state bucket must carry a bucket policy, the deny-insecure-transport policy is the only one attached."
  }

  assert {
    condition     = local.state_bucket_logging == tomap({ target_bucket = module.state_logs[0].s3_bucket_id, target_prefix = "state/" })
    error_message = "By default the state bucket must log access to the companion log bucket under state/."
  }

  assert {
    condition     = length(module.state_logs) == 1 && local.log_bucket == "example-tf-state-eu-west-1-logs" && output.log_bucket == module.state_logs[0].s3_bucket_id
    error_message = "The companion access log bucket must be created by default."
  }
}

run "no_lock_table_by_default" {
  command = apply

  assert {
    condition     = length(aws_dynamodb_table.terraform_state_lock) == 0
    error_message = "No DynamoDB lock table may be created unless asked for, S3 native locking is the default."
  }

  assert {
    condition     = output.dynamodb_table == null
    error_message = "dynamodb_table must be null when no lock table is created."
  }
}

run "lock_table_toggle_creates_an_encrypted_lockid_table" {
  command = apply

  variables {
    create_dynamodb_table           = true
    dynamodb_table_name             = "example-terraform-state-lock"
    dynamodb_point_in_time_recovery = true
  }

  assert {
    condition     = length(aws_dynamodb_table.terraform_state_lock) == 1
    error_message = "create_dynamodb_table must create exactly one lock table."
  }

  assert {
    condition = (
      aws_dynamodb_table.terraform_state_lock[0].hash_key == "LockID"
      && one(aws_dynamodb_table.terraform_state_lock[0].attribute).name == "LockID"
      && one(aws_dynamodb_table.terraform_state_lock[0].attribute).type == "S"
    )
    error_message = "The S3 backend locks on a string LockID hash key and fails with any other key schema."
  }

  assert {
    condition     = aws_dynamodb_table.terraform_state_lock[0].server_side_encryption[0].enabled
    error_message = "The lock table must be encrypted at rest."
  }

  assert {
    condition     = aws_dynamodb_table.terraform_state_lock[0].point_in_time_recovery[0].enabled
    error_message = "dynamodb_point_in_time_recovery must reach the table."
  }

  assert {
    condition     = aws_dynamodb_table.terraform_state_lock[0].name == "example-terraform-state-lock" && output.dynamodb_table == aws_dynamodb_table.terraform_state_lock[0].id
    error_message = "dynamodb_table must return the lock table name for the backend block."
  }
}

run "external_logging_target_replaces_the_companion_bucket" {
  command = apply

  variables {
    state_bucket_logging = {
      target_bucket = "example-central-logs"
      target_prefix = "tf-state/"
    }
  }

  assert {
    condition     = length(module.state_logs) == 0 && output.log_bucket == null
    error_message = "An explicit state_bucket_logging target must suppress the companion log bucket."
  }

  assert {
    condition     = local.state_bucket_logging == tomap({ target_bucket = "example-central-logs", target_prefix = "tf-state/" })
    error_message = "The state bucket must log to the explicit target unchanged."
  }
}

run "disabling_the_log_bucket_turns_access_logging_off" {
  command = apply

  variables {
    create_log_bucket = false
  }

  assert {
    condition     = length(module.state_logs) == 0 && output.log_bucket == null
    error_message = "create_log_bucket = false must not create the companion log bucket."
  }

  assert {
    condition     = length(local.state_bucket_logging) == 0
    error_message = "With no log bucket and no explicit target the state bucket must not point logging at a bucket that does not exist."
  }
}

run "state_versions_are_kept_by_default" {
  command = apply

  assert {
    condition     = module.terraform_state.s3_bucket_lifecycle_configuration_rules == null
    error_message = "Without state_noncurrent_version_expiration_days every state version must be kept."
  }
}

run "log_bucket_name_versioning_and_state_expiry_reach_the_buckets" {
  command = apply

  variables {
    log_bucket_name                          = "example-tf-state-log"
    log_bucket_versioning                    = true
    state_noncurrent_version_expiration_days = 365
    state_bucket_policy = jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource  = "arn:aws:s3:::example-tf-state-eu-west-1/*"
        Condition = { ArnNotEquals = { "aws:PrincipalArn" = "arn:aws:iam::123456789012:role/terraform" } }
      }]
    })
  }

  assert {
    condition     = local.log_bucket == "example-tf-state-log" && local.state_bucket_logging.target_bucket == module.state_logs[0].s3_bucket_id
    error_message = "log_bucket_name must name the companion bucket and stay the logging target."
  }

  assert {
    condition     = module.state_logs[0].aws_s3_bucket_versioning_status == "Enabled"
    error_message = "log_bucket_versioning must version the companion bucket."
  }

  assert {
    condition     = one(one(module.terraform_state.s3_bucket_lifecycle_configuration_rules).noncurrent_version_expiration).noncurrent_days == 365
    error_message = "state_noncurrent_version_expiration_days must reach the lifecycle rule of the state bucket."
  }

  assert {
    condition     = one(one(module.state_logs[0].s3_bucket_lifecycle_configuration_rules).noncurrent_version_expiration).noncurrent_days == 30
    error_message = "A versioned log bucket must delete noncurrent versions, or logs outlive their retention."
  }
}

run "log_bucket_prefix_reaches_the_state_bucket_and_the_log_bucket_keeps_its_policy" {
  command = apply

  variables {
    log_bucket_name                     = "example-tf-state-log"
    log_bucket_prefix                   = "s3/example-tf-state/"
    log_bucket_control_object_ownership = false
  }

  assert {
    condition     = local.state_bucket_logging == tomap({ target_bucket = module.state_logs[0].s3_bucket_id, target_prefix = "s3/example-tf-state/" })
    error_message = "log_bucket_prefix must reach the logging configuration of the state bucket."
  }

  assert {
    condition     = module.state_logs[0].s3_bucket_policy != ""
    error_message = "The log bucket must keep the policy that lets S3 deliver logs when its object ownership is not managed."
  }
}

run "further_lifecycle_rules_join_the_state_version_expiry" {
  command = apply

  variables {
    state_noncurrent_version_expiration_days = 365
    state_bucket_lifecycle_rules = [
      {
        id                                     = "abort-incomplete-multipart-upload"
        enabled                                = true
        abort_incomplete_multipart_upload_days = 14
        noncurrent_version_transition          = [{ days = 30, storage_class = "STANDARD_IA" }]
      },
      {
        id         = "expire-reports"
        enabled    = true
        filter     = { prefix = "reports/" }
        expiration = { days = 30 }
      },
    ]
  }

  assert {
    condition     = [for r in module.terraform_state.s3_bucket_lifecycle_configuration_rules : r.id] == ["expire-noncurrent-versions", "abort-incomplete-multipart-upload", "expire-reports"]
    error_message = "state_bucket_lifecycle_rules must be added to the version expiry rule, not replace it."
  }

  assert {
    condition     = one(module.terraform_state.s3_bucket_lifecycle_configuration_rules[2].filter).prefix == "reports/"
    error_message = "The filter of a further rule must reach the bucket, or the rule applies to the state itself."
  }
}

run "lifecycle_rule_with_a_top_level_prefix_is_refused" {
  command = plan

  variables {
    state_bucket_lifecycle_rules = [
      {
        id         = "expire-reports"
        enabled    = true
        prefix     = "reports/"
        expiration = { days = 30 }
      },
    ]
  }

  expect_failures = [var.state_bucket_lifecycle_rules]
}

run "lifecycle_rule_with_a_misspelt_key_is_refused" {
  command = plan

  variables {
    state_bucket_lifecycle_rules = [
      {
        id         = "expire-reports"
        enabled    = true
        filters    = { prefix = "reports/" }
        expiration = { days = 30 }
      },
    ]
  }

  expect_failures = [var.state_bucket_lifecycle_rules]
}

run "lifecycle_rule_with_a_misspelt_filter_key_is_refused" {
  command = plan

  variables {
    state_bucket_lifecycle_rules = [
      {
        id         = "expire-reports"
        enabled    = true
        filter     = { prefixes = "reports/" }
        expiration = { days = 30 }
      },
    ]
  }

  expect_failures = [var.state_bucket_lifecycle_rules]
}

run "lifecycle_rule_with_the_id_of_the_version_expiry_is_refused" {
  command = plan

  variables {
    state_bucket_lifecycle_rules = [
      {
        id                            = "expire-noncurrent-versions"
        enabled                       = true
        noncurrent_version_expiration = { days = 30 }
      },
    ]
  }

  expect_failures = [var.state_bucket_lifecycle_rules]
}

run "lifecycle_rules_with_the_same_id_are_refused" {
  command = plan

  variables {
    state_bucket_lifecycle_rules = [
      {
        id         = "expire-reports"
        enabled    = true
        filter     = { prefix = "reports/" }
        expiration = { days = 30 }
      },
      {
        id         = "expire-reports"
        enabled    = true
        filter     = { prefix = "inventory/" }
        expiration = { days = 14 }
      },
    ]
  }

  expect_failures = [var.state_bucket_lifecycle_rules]
}
