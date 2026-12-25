variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key ARN for encryption"
  type        = string
}

variable "retention_in_days" {
  description = "CloudWatch log retention in days"
  type        = number
  default     = 365
}

variable "cloudwatch_role_name" {
  description = "Name of the IAM role CloudTrail assumes to deliver events to CloudWatch Logs. IAM role names are unique per account, so set a distinct name for each instance of this module in one account."
  type        = string
  default     = "cloudtrail-cloudwatch"
}

variable "log_expiration_days" {
  description = "Days after which the log files in S3 expire. Null keeps them forever. A longer object_lock_retention_days takes precedence. On a versioned bucket S3 keeps an expired or deleted file for the same number of days again."
  type        = number
  default     = 90

  validation {
    condition     = var.log_expiration_days == null ? true : var.log_expiration_days >= 90
    error_message = "The log_expiration_days value must be at least 90, or null."
  }
}

variable "versioning_enabled" {
  description = "Version the trail bucket, so that a deleted or overwritten log file can be restored. Setting object_lock_retention_days or deny_log_deletion turns this on as well."
  type        = bool
  default     = false
}

variable "object_lock_retention_days" {
  description = "Days for which S3 Object Lock keeps every new log file from being deleted or overwritten. Null leaves Object Lock off. AWS cannot turn Object Lock off again on a bucket or suspend its versioning, so before setting this back to null set versioning_enabled to true, or the apply fails. Files already locked stay locked."
  type        = number
  default     = null

  validation {
    condition     = var.object_lock_retention_days == null ? true : var.object_lock_retention_days >= 1
    error_message = "The object_lock_retention_days value must be at least 1, or null."
  }
}

variable "object_lock_mode" {
  description = "GOVERNANCE lets a principal with s3:BypassGovernanceRetention delete a locked log file. COMPLIANCE lets nobody delete it before the retention ends, the root user included."
  type        = string
  default     = "GOVERNANCE"

  validation {
    condition     = contains(["GOVERNANCE", "COMPLIANCE"], var.object_lock_mode)
    error_message = "The object_lock_mode value must be GOVERNANCE or COMPLIANCE."
  }
}

variable "deny_log_deletion" {
  description = "Deny every principal in the bucket policy to delete log files or the bucket, or to bypass a governance lock. This also versions the bucket, so that an overwritten log file can be restored. Lifecycle rules still expire log files. A principal that may change the bucket policy can remove the statement."
  type        = bool
  default     = false
}

variable "tamper_alarm_targets" {
  description = "SNS topic or Lambda function ARNs that EventBridge notifies when a trail in this Region is stopped, changed or deleted, or when the policy, lock, versioning, lifecycle, encryption or public access block of the trail bucket changes. The key of each entry becomes the target ID. The topic policy or the function's permission must allow events.amazonaws.com to call it from tamper_alarm_rule_arn."
  type        = map(string)
  default     = {}

  validation {
    condition     = length(var.tamper_alarm_targets) <= 5
    error_message = "EventBridge allows at most 5 targets for a rule."
  }
}
