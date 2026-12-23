variable "name_prefix" {
  description = "Used as a name prefix for resources"
  type        = string
}

variable "dynamodb_table_name" {
  description = "Name of the DynamoDB Table for locking Terraform state."
  default     = "terraform-state-lock"
  type        = string
}

variable "dynamodb_table_tags" {
  description = "Tags of the DynamoDB Table for locking Terraform state."
  default = {
    Name       = "terraform-state-lock"
    Automation = "Terraform"
  }
  type = map(string)
}

variable "region" {
  description = "AWS region."
  type        = string
}

variable "bucket_purpose" {
  description = "Name to identify the bucket's purpose"
  default     = "tf-state"
  type        = string
}


variable "state_bucket_tags" {
  type        = map(string)
  default     = { Automation : "Terraform" }
  description = "Tags to associate with the bucket storing the Terraform state files"
}

variable "state_bucket_force_destroy" {
  type        = bool
  default     = false
  description = "Allow destroying the state bucket while it still holds objects. A destroy then removes every object version along with the bucket, so versioning does not keep the Terraform state recoverable. Leave disabled unless the bucket is genuinely disposable."
}

variable "state_bucket_kms_key_id" {
  type        = string
  default     = null
  description = "KMS key ID, ARN or alias used to encrypt the state bucket with SSE-KMS. Leave null to keep SSE-S3 (AES256). Every principal that runs Terraform against this backend needs kms:Decrypt and kms:GenerateDataKey on the key, so grant that before pointing an existing bucket at a key, otherwise state reads start failing."
}

variable "state_bucket_policy" {
  type        = string
  default     = null
  description = "JSON bucket policy for the state bucket, merged with the statement that denies insecure transport. A deny that leaves out the principal running Terraform locks it out of the state."
}

variable "state_noncurrent_version_expiration_days" {
  type        = number
  default     = null
  description = "Days after which noncurrent versions of the state files are deleted. Leave null to keep every version."
}

variable "state_bucket_lifecycle_rules" {
  type        = any
  default     = []
  description = "Further lifecycle rules for the state bucket, in the format of lifecycle_rule of terraform-aws-modules/s3-bucket. They are added to the rule of state_noncurrent_version_expiration_days. Limit a rule to a prefix with filter = { prefix = \"reports/\" }. A rule that expires current objects without a filter deletes the live state."

  # s3-bucket silently ignores any other key, so a mistyped filter covers the whole bucket
  validation {
    condition = alltrue([
      for rule in var.state_bucket_lifecycle_rules : length(setsubtract(keys(rule), [
        "id",
        "enabled",
        "status",
        "filter",
        "abort_incomplete_multipart_upload_days",
        "expiration",
        "transition",
        "noncurrent_version_expiration",
        "noncurrent_version_transition",
        ])) == 0 && length(setsubtract(try(keys(rule.filter), []), [
        "prefix",
        "tag",
        "tags",
        "object_size_greater_than",
        "object_size_less_than",
      ])) == 0
    ])
    error_message = "A rule in state_bucket_lifecycle_rules has a key that would be ignored. Write a prefix as filter = { prefix = \"reports/\" }."
  }

  validation {
    condition = (
      alltrue([for rule in var.state_bucket_lifecycle_rules : try(rule.id, null) != null])
      && length(distinct([for rule in var.state_bucket_lifecycle_rules : try(rule.id, null)])) == length(var.state_bucket_lifecycle_rules)
      && !contains([for rule in var.state_bucket_lifecycle_rules : try(rule.id, null)], "expire-noncurrent-versions")
    )
    error_message = "Every rule in state_bucket_lifecycle_rules needs its own id. The id expire-noncurrent-versions belongs to state_noncurrent_version_expiration_days."
  }
}

variable "state_bucket_logging" {
  type        = map(string)
  default     = {}
  description = "S3 server access logging for the state bucket, e.g. { target_bucket = \"my-log-bucket\", target_prefix = \"tf-state/\" }. The target bucket must already exist and allow log delivery. Setting this overrides create_log_bucket and sends logs to the bucket named here instead."
}

variable "create_log_bucket" {
  type        = bool
  default     = true
  description = "Create a companion bucket to receive the state bucket's S3 server access logs. Ignored when state_bucket_logging is set. Disable only if access to Terraform state is already recorded elsewhere, e.g. by a CloudTrail S3 data event selector."
}

variable "log_bucket_name" {
  type        = string
  default     = null
  description = "Name of the companion access log bucket. Leave null for the state bucket name with the suffix -logs."
}

variable "log_bucket_versioning" {
  type        = bool
  default     = false
  description = "Version the companion access log bucket. Noncurrent versions are deleted after 30 days."
}

variable "log_bucket_prefix" {
  type        = string
  default     = "state/"
  description = "Prefix of the access logs in the companion bucket. Ignored when state_bucket_logging is set."
}

variable "log_bucket_control_object_ownership" {
  type        = bool
  default     = true
  description = "Set BucketOwnerEnforced on the companion access log bucket, which disables its ACLs. AWS rejects that for a bucket whose ACL still grants access to the S3 log delivery group. Set to false to leave object ownership and the ACL of such a bucket as they are. Log delivery then works through the ACL and through the bucket policy."
}

variable "log_retention_days" {
  type        = number
  default     = 365
  description = "Days to retain state bucket access logs before expiry. Only used when create_log_bucket is true."
}

variable "dynamodb_point_in_time_recovery" {
  type        = bool
  default     = false
  description = "Point-in-time recovery options"
}

variable "create_dynamodb_table" {
  type        = bool
  default     = false
  description = "Create DynamoDB table for Terraform state locking. Not needed when using S3 native locking (use_lockfile = true in backend config, requires Terraform 1.10+)."
}
