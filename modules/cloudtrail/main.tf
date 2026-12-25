data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  trail_name = "${var.name_prefix}-global-events"

  # Read from the log group ARN because no attribute of data.aws_region works across the whole
  # allowed provider range: region does not exist before v6, and v6 deprecates both name and id.
  region = split(":", aws_cloudwatch_log_group.cloudtrail.arn)[3]

  # Built by hand: the trail depends on the bucket policy, so the policy cannot
  # reference aws_cloudtrail.main.arn without a dependency cycle.
  trail_arn = "arn:${data.aws_partition.current.partition}:cloudtrail:${local.region}:${data.aws_caller_identity.current.account_id}:trail/${local.trail_name}"

  versioning_enabled = var.versioning_enabled || var.deny_log_deletion || var.object_lock_retention_days != null

  // Expiring a locked log file only hides it: S3 keeps and bills the version until the lock ends.
  log_expiration_days = var.log_expiration_days == null ? null : max(var.log_expiration_days, coalesce(var.object_lock_retention_days, 0))
}

resource "aws_cloudwatch_log_group" "cloudtrail" {
  name = "${var.name_prefix}-cloudtrail-logs"

  kms_key_id        = var.kms_key_arn
  retention_in_days = var.retention_in_days
}

resource "aws_cloudtrail" "main" {
  # checkov:skip=CKV_AWS_252: Ensure CloudTrail defines an SNS Topic: We don't need SNS notifications here
  name           = local.trail_name
  s3_bucket_name = aws_s3_bucket.cloudtrail.id

  enable_log_file_validation = true
  is_multi_region_trail      = true
  is_organization_trail      = false // cannot be true since this is not a management account

  cloud_watch_logs_role_arn  = aws_iam_role.cloudtrail.arn
  cloud_watch_logs_group_arn = "${aws_cloudwatch_log_group.cloudtrail.arn}:*" # CloudTrail requires the Log Stream wildcard

  kms_key_id = var.kms_key_arn

  // kms.amazonaws.com is deliberately not excluded. The exclusion drops every
  // KMS control-plane event, not just the noisy Decrypt/GenerateDataKey ones —
  // including ScheduleKeyDeletion, DisableKey and PutKeyPolicy. Scheduling
  // deletion of the key that protects RDS, EBS and EKS secrets would then leave
  // no trail record for an alarm to fire on. Management events are free on the
  // first trail; data events are the cost driver.
  event_selector {
    exclude_management_event_sources = [
      "rdsdata.amazonaws.com"
    ]
  }

  depends_on = [
    aws_s3_bucket_policy.cloudtrail,
  ]
}

resource "aws_s3_bucket" "cloudtrail" {
  # checkov:skip=CKV_AWS_18: Access logging not needed for CloudTrail bucket
  # checkov:skip=CKV_AWS_21: Versioning is a choice of the caller, see versioning_enabled
  # checkov:skip=CKV_AWS_144: Cross-region replication not needed here
  # checkov:skip=CKV2_AWS_62: Event notifications not needed here
  bucket = "${var.name_prefix}-cloudtrail-global-events"
}

resource "aws_s3_bucket_versioning" "cloudtrail" {
  count = local.versioning_enabled ? 1 : 0

  bucket = aws_s3_bucket.cloudtrail.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_object_lock_configuration" "cloudtrail" {
  count = var.object_lock_retention_days == null ? 0 : 1

  bucket = aws_s3_bucket.cloudtrail.id

  rule {
    default_retention {
      mode = var.object_lock_mode
      days = var.object_lock_retention_days
    }
  }

  depends_on = [aws_s3_bucket_versioning.cloudtrail]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.bucket

  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = var.kms_key_arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_policy" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid    = "AWSCloudTrailAclCheck"
        Effect = "Allow"
        Principal = {
          Service = "cloudtrail.amazonaws.com"
        }
        Action   = "s3:GetBucketAcl"
        Resource = aws_s3_bucket.cloudtrail.arn
        Condition = {
          StringEquals = {
            "aws:SourceArn" = local.trail_arn
          }
        }
      },
      {
        Sid    = "AWSCloudTrailWrite"
        Effect = "Allow"
        Principal = {
          Service = "cloudtrail.amazonaws.com"
        }
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.cloudtrail.arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"
        Condition = {
          StringEquals = {
            "s3:x-amz-acl"  = "bucket-owner-full-control"
            "aws:SourceArn" = local.trail_arn
          }
        }
      },
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.cloudtrail.arn,
          "${aws_s3_bucket.cloudtrail.arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      }
      ], var.deny_log_deletion ? [
      {
        Sid       = "DenyLogDeletion"
        Effect    = "Deny"
        Principal = "*"
        Action = [
          "s3:BypassGovernanceRetention",
          "s3:DeleteBucket",
          "s3:DeleteObject",
          "s3:DeleteObjectVersion",
        ]
        Resource = [
          aws_s3_bucket.cloudtrail.arn,
          "${aws_s3_bucket.cloudtrail.arn}/*",
        ]
      }
    ] : [])
  })
}

resource "aws_s3_bucket_public_access_block" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id

  restrict_public_buckets = true
  block_public_policy     = true

  ignore_public_acls = true
  block_public_acls  = true
}

resource "aws_s3_bucket_lifecycle_configuration" "cloudtrail" {
  #checkov:skip=CKV_AWS_300:Abort incomplete multipart upload is configured in the 'all' rule
  bucket = aws_s3_bucket.cloudtrail.id

  rule {
    id     = "all"
    status = "Enabled"

    filter {
      prefix = ""
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 3
    }
  }

  rule {
    id     = "log"
    status = "Enabled"

    dynamic "expiration" {
      for_each = local.log_expiration_days == null ? [] : [local.log_expiration_days]

      content {
        days = expiration.value
      }
    }

    // Expiration in a versioned bucket deletes nothing, it only adds a delete marker.
    dynamic "noncurrent_version_expiration" {
      for_each = local.versioning_enabled && local.log_expiration_days != null ? [local.log_expiration_days] : []

      content {
        noncurrent_days = noncurrent_version_expiration.value
      }
    }

    // Prefix only. CloudTrail does not tag the objects it delivers, so adding a
    // tag condition here makes the rule match nothing at all — the expiration
    // and both transitions below silently never run.
    filter {
      prefix = "AWSLogs/"
    }

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    transition {
      days          = 60
      storage_class = "GLACIER"
    }
  }

  // A separate rule, because S3 rejects expired_object_delete_marker next to days.
  dynamic "rule" {
    for_each = local.versioning_enabled && local.log_expiration_days != null ? [true] : []

    content {
      id     = "expired-delete-markers"
      status = "Enabled"

      filter {
        prefix = "AWSLogs/"
      }

      expiration {
        expired_object_delete_marker = true
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.cloudtrail]
}

resource "aws_iam_role" "cloudtrail" {
  name = var.cloudwatch_role_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "cloudtrail.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "cloudtrail_cloudwatch" {
  name = "cloudtrail"
  role = aws_iam_role.cloudtrail.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "AWSCloudTrailCreateLogStream2014110"
        Effect   = "Allow"
        Action   = "logs:CreateLogStream"
        Resource = "${aws_cloudwatch_log_group.cloudtrail.arn}:*"
      },
      {
        Sid      = "AWSCloudTrailPutLogEvents20141101"
        Effect   = "Allow"
        Action   = "logs:PutLogEvents"
        Resource = "${aws_cloudwatch_log_group.cloudtrail.arn}:*"
      }
    ]
  })
}

resource "aws_cloudwatch_event_rule" "tamper" {
  count = length(var.tamper_alarm_targets) > 0 ? 1 : 0

  name        = "${var.name_prefix}-cloudtrail-tamper"
  description = "A trail was stopped or changed, or the protection of the trail bucket was changed"

  event_pattern = jsonencode({
    detail-type = ["AWS API Call via CloudTrail"]
    "$or" = [
      {
        source = ["aws.cloudtrail"]
        detail = {
          eventName = [
            "DeleteTrail",
            "PutEventSelectors",
            "StopLogging",
            "UpdateTrail",
          ]
        }
      },
      {
        source = ["aws.s3"]
        detail = {
          // CloudTrail logs the PutBucketLifecycleConfiguration API as PutBucketLifecycle.
          eventName = [
            "DeleteBucket",
            "DeleteBucketEncryption",
            "DeleteBucketLifecycle",
            "DeleteBucketPolicy",
            "DeleteBucketPublicAccessBlock",
            "PutBucketEncryption",
            "PutBucketLifecycle",
            "PutBucketObjectLockConfiguration",
            "PutBucketPolicy",
            "PutBucketPublicAccessBlock",
            "PutBucketVersioning",
          ]
          requestParameters = {
            bucketName = [aws_s3_bucket.cloudtrail.id]
          }
        }
      },
    ]
  })
}

resource "aws_cloudwatch_event_target" "tamper" {
  for_each = var.tamper_alarm_targets

  rule      = aws_cloudwatch_event_rule.tamper[0].name
  target_id = each.key
  arn       = each.value
}
