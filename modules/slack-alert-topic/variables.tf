variable "name" {
  description = "Name of the SNS topic"
  type        = string
  default     = "cloudwatch-alarms"

  validation {
    condition     = can(regex("^[A-Za-z0-9_-]{1,64}$", var.name))
    error_message = "name may hold up to 64 letters, digits, hyphens and underscores, because the Lambda statement ID contains it."
  }
}

variable "region" {
  description = "Region of the topic. CloudWatch alarms and RDS events can publish only to a topic in their own Region. Unset, the provider's Region applies."
  type        = string
  default     = null
}

variable "lambda_function_arn" {
  description = "ARN of the function that posts to Slack, the lambda_function_arn output of the aws-events-to-slack module. It may live in another Region."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:lambda:[a-z0-9-]+:[0-9]{12}:function:[A-Za-z0-9_-]+$", var.lambda_function_arn))
    error_message = "Supply the function ARN without a version or an alias."
  }
}

variable "lambda_statement_id" {
  description = "Statement ID of the Lambda permission. Set it to the present ID when an existing permission moves into the module, because a change replaces the permission."
  type        = string
  default     = null
}

variable "sns_service_principal" {
  description = "Service principal in the Lambda permission. When the topic or the function is in an opt-in Region, SNS delivers only through a Regional principal such as sns.me-central-1.amazonaws.com."
  type        = string
  default     = "sns.amazonaws.com"

  validation {
    condition     = can(regex("^sns\\.([a-z0-9-]+\\.)?amazonaws\\.com$", var.sns_service_principal))
    error_message = "Use sns.amazonaws.com or sns.<region>.amazonaws.com."
  }
}

variable "publisher_services" {
  description = "AWS services of this account that may publish to the topic"
  type        = list(string)
  default     = ["cloudwatch.amazonaws.com", "events.rds.amazonaws.com"]
}

variable "kms_key_arn" {
  description = "Customer managed KMS key for the topic. Its policy must let every service in publisher_services use kms:GenerateDataKey* and kms:Decrypt, or their messages are lost."
  type        = string
  default     = null
}

variable "rds_event_subscriptions" {
  description = "RDS event subscriptions that publish to the topic. source_type is a value such as db-instance or db-cluster. Without source_ids every source of that type counts, and without event_categories every category."
  type = map(object({
    name             = optional(string)
    source_type      = string
    source_ids       = optional(list(string))
    event_categories = optional(list(string))
  }))
  default = {}
}

variable "rds_event_ids" {
  description = "RDS event IDs to forward, such as RDS-EVENT-0049. Unset, every subscribed event goes to Slack. Set, the subscription passes these events and CloudWatch alarms, and drops everything else on the topic."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.rds_event_ids : can(regex("^RDS-EVENT-[0-9]{4}$", id))])
    error_message = "Each entry must look like RDS-EVENT-0049."
  }
}
