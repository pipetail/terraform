variable "name" {
  description = "Name prefix for all created resources (function, IAM role, event rules, SNS topics). Use a distinct value per module instance to avoid collisions."
  type        = string
  default     = "aws-events-to-slack"
}

variable "lambda_version" {
  description = "Version of the published aws-events-to-slack Lambda package to deploy. Resolves to the GitHub release asset aws-events-to-slack-<version>.zip from tag aws-events-to-slack-v<version>."
  type        = string

  validation {
    condition     = can(regex("^2[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)$", var.lambda_version))
    error_message = "Use an aws-events-to-slack 2.x.y package. Version 1 cannot read the Slack secret ARN."
  }
}

# name is ForceNew on all of these, and replacing an SNS topic silently drops
# subscribers the module does not own (AWS Chatbot, hand-added endpoints) while
# re-sending confirmation requests for the ones it does. Adopting this module over
# an existing deployment therefore needs a way to keep the names already in place.
variable "resource_names" {
  description = "Override individual resource names to match an existing deployment. Each unset field falls back to the var.name-prefixed default."
  type = object({
    daily_check_rule      = optional(string)
    health_rule           = optional(string)
    budgets_topic         = optional(string)
    db_monitoring_topic   = optional(string)
    anomaly_monitor       = optional(string)
    anomaly_subscription  = optional(string)
    cloudtrail_api_rule   = optional(string)
    cloudtrail_login_rule = optional(string)
  })
  default = {}
}

variable "account_name" {
  description = "AWS account name for Slack notifications"
  type        = string
}

variable "regions" {
  description = "Comma-separated AWS regions for multi-region checks"
  type        = string
}

variable "slack_channel" {
  description = "Slack channel ID to post notifications to"
  type        = string
}

variable "slack_webhook_secret_arn" {
  description = "ARN of an externally-managed Secrets Manager secret holding the webhook URL and optionally a SLACK_BOT_TOKEN key"
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:secretsmanager:[a-z0-9-]+:[0-9]{12}:secret:[a-zA-Z0-9/_+=.@-]+-[A-Za-z0-9]{6}$", var.slack_webhook_secret_arn))
    error_message = "Supply the full Secrets Manager ARN including its six-character suffix."
  }
}

variable "slack_webhook_kms_key_arn" {
  description = "Customer managed KMS key ARN for the Slack secret. Leave unset for the default Secrets Manager key."
  type        = string
  default     = null

  validation {
    condition     = var.slack_webhook_kms_key_arn == null || can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[a-zA-Z0-9-]+$", var.slack_webhook_kms_key_arn))
    error_message = "Supply the ARN of one KMS key."
  }
}

variable "slack_webhook_secret_key" {
  description = "Key inside the Secrets Manager secret holding the webhook URL. Override when the secret rotated the URL under a different key."
  type        = string
  default     = "WEBHOOK_URL"
}

variable "thresholds_url" {
  description = "Optional URL shown in budget alerts pointing to where alert thresholds are configured. When empty, the link is omitted."
  type        = string
  default     = ""
}

variable "health_event_categories" {
  description = "AWS Health event categories (eventTypeCategory) to forward. Empty list (default) forwards all categories. Valid values: issue, accountNotification, scheduledChange, investigation."
  type        = list(string)
  default     = []
}

variable "health_detail_types" {
  description = "EventBridge detail-type values to match on AWS Health events. The default matches the standard health feed. Set to [] to drop the detail-type condition entirely and forward every AWS Health detail-type (e.g. \"AWS Health Abuse Event\"), which also matches rules created before this filter existed."
  type        = list(string)
  default     = ["AWS Health Event"]
}

variable "create_account_global_resources" {
  description = "Create account-global resources (daily scheduled check, budget/cost-anomaly SNS, Cost Explorer anomaly monitor). Set false on secondary-region instances that should only capture regional EventBridge events."
  type        = bool
  default     = true
}

variable "log_retention_days" {
  description = "CloudWatch log group retention in days for the Lambda"
  type        = number
  default     = 30
}

variable "timeout" {
  description = "Lambda function timeout in seconds"
  type        = number
  default     = 300
}

variable "access_key_warning_days" {
  description = "Warn when IAM access keys are older than this many days"
  type        = number
  default     = 365
}

variable "rds_maintenance_ignored_actions" {
  description = "RDS pending maintenance action types, such as os-upgrade, that the daily check leaves out of its Slack report. A resource with only ignored actions is not listed, and no report is sent when no action is left. The empty default reports every action that has an apply date. An undated action is optional and is never reported."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for action in var.rds_maintenance_ignored_actions : can(regex("^[a-z0-9-]+$", action))])
    error_message = "Each entry must be an RDS action type such as os-upgrade: lowercase letters, digits and hyphens."
  }
}

variable "daily_check_schedule" {
  description = "EventBridge schedule expression for the daily maintenance/EOL/hygiene check"
  type        = string
  default     = "cron(0 9 * * ? *)"
}

variable "anomaly_threshold" {
  description = "Cost anomaly threshold in USD"
  type        = string
  default     = "50"
}

variable "notification_emails" {
  description = "List of emails to notify on Lambda errors"
  type        = list(string)
  default     = []
}

variable "cloudtrail_enabled" {
  description = "Enable CloudTrail security event forwarding via EventBridge"
  type        = bool
  default     = false
}

variable "cloudtrail_extended_events_enabled" {
  description = "Also report CloudTrail calls that change the trust of a role, inline policies, group membership, passwords, MFA devices and identity providers, and calls that weaken KMS keys, databases, snapshots, backups, secrets, buckets and the trail. Terraform's own applies report too. Has no effect without cloudtrail_enabled."
  type        = bool
  default     = false
}

variable "cloudtrail_forward_regions" {
  description = "Regions whose IAM calls and console logins are forwarded to this region, where the rules of cloudtrail_enabled match them. AWS records IAM calls only in us-east-1 and logins in the region of the sign-in endpoint. Has no effect without cloudtrail_enabled."
  type        = set(string)
  default     = []
}

variable "rds_monitoring_enabled" {
  description = "Enable RDS monitoring SNS topic and Lambda subscription"
  type        = bool
  default     = false
}

variable "backup_failures_enabled" {
  description = "Post AWS Backup jobs and copy jobs that failed, were aborted or expired to Slack. Covers the jobs of the region of this instance."
  type        = bool
  default     = false
}
