variable "regions" {
  description = "Regions the regional controls apply to, except GuardDuty, which has guardduty_regions. The default is every Region enabled in the account, so a Region opted in later is covered by the next apply. Pass a list when a service control policy denies some Regions."
  type        = set(string)
  default     = null

  validation {
    condition     = var.regions == null ? true : length(var.regions) > 0
    error_message = "Pass at least one Region, or leave regions unset for every enabled Region."
  }
}

variable "ebs_encryption_enabled" {
  description = "Encrypt new EBS volumes and snapshot copies by default, with the default EBS key of each Region. Existing volumes do not change. A snapshot encrypted with the AWS managed key cannot be shared with another account."
  type        = bool
  default     = false
}

variable "ebs_snapshot_public_access_blocked" {
  description = "Block public sharing of EBS snapshots. Snapshots that are public now stop being public until this is turned off again. Sharing with named accounts still works, and public AMIs are not affected."
  type        = bool
  default     = false
}

variable "imdsv2_required" {
  description = "Require IMDSv2 on new instances that do not set http_tokens themselves. Running instances do not change. Software that speaks only IMDSv1 loses its credentials on such an instance."
  type        = bool
  default     = false
}

variable "imds_hop_limit" {
  description = "Account default for the IMDS hop limit, used only with imdsv2_required. It reaches every launch template that sets no hop limit of its own. A limit of 2 lets a container on a bridge network read the instance role. The default sets no preference."
  type        = number
  default     = null

  validation {
    condition     = var.imds_hop_limit == null ? true : var.imds_hop_limit >= 1 && var.imds_hop_limit <= 64
    error_message = "The hop limit must be between 1 and 64."
  }
}

variable "default_security_groups_closed" {
  description = "Remove every rule from the default security group of the default VPC in each Region. Anything that still uses that group loses its traffic. Regions without a default VPC are skipped."
  type        = bool
  default     = false
}

variable "s3_public_access_blocked" {
  description = "Turn on all four S3 Block Public Access settings for the whole account. Every bucket that serves objects through a public policy or ACL stops doing so."
  type        = bool
  default     = false
}

variable "access_analyzer_enabled" {
  description = "Create an IAM Access Analyzer for external access, with the account as its zone of trust. AWS allows one per account and Region."
  type        = bool
  default     = false
}

variable "access_analyzer_name" {
  description = "Name of the analyzer in each Region. Set it to the present name when adopting an analyzer, because a new name replaces it."
  type        = string
  default     = "account"
}

variable "password_policy_enabled" {
  description = "Manage the password policy for IAM users. It replaces the whole policy the account has now. A present password is checked against it only when the user changes it, except for max_age_days."
  type        = bool
  default     = false
}

variable "password_policy" {
  description = "Settings of the password policy. All four character classes are always required. max_age_days expires passwords, present ones included. Unset, a new policy has no expiry and an imported one keeps its own."
  type = object({
    minimum_length   = optional(number, 14)
    reuse_prevention = optional(number, 24)
    max_age_days     = optional(number)
  })
  default  = {}
  nullable = false
}

variable "guardduty_regions" {
  description = "Regions with a GuardDuty detector. Empty means no GuardDuty. Removing a Region deletes its detector and all its findings. Use guardduty_suspended_regions to stop the cost and keep them."
  type        = set(string)
  default     = []
  nullable    = false
}

variable "guardduty_suspended_regions" {
  description = "Regions out of guardduty_regions whose detector is suspended. It analyzes nothing, costs nothing and keeps its findings."
  type        = set(string)
  default     = []
  nullable    = false
}

variable "guardduty_features" {
  description = "Paid GuardDuty features to turn on in every GuardDuty Region: S3_DATA_EVENTS, EKS_AUDIT_LOGS, EBS_MALWARE_PROTECTION, RDS_LOGIN_EVENTS, LAMBDA_NETWORK_LOGS, RUNTIME_MONITORING, AI_PROTECTION. Each feature left out is turned off. The foundational analysis of CloudTrail management events, VPC flow logs and DNS logs is always on."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([for feature in var.guardduty_features : contains([
      "S3_DATA_EVENTS",
      "EKS_AUDIT_LOGS",
      "EBS_MALWARE_PROTECTION",
      "RDS_LOGIN_EVENTS",
      "LAMBDA_NETWORK_LOGS",
      "RUNTIME_MONITORING",
      "AI_PROTECTION",
    ], feature)])
    error_message = "Unknown GuardDuty feature. See the description of guardduty_features for the valid names."
  }
}

variable "guardduty_feature_options" {
  description = "Sub-settings to turn on for an enabled feature. EC2_AGENT_MANAGEMENT, ECS_FARGATE_AGENT_MANAGEMENT and EKS_ADDON_MANAGEMENT let GuardDuty install the agent of RUNTIME_MONITORING. RDS_DATA_RISK adds query analysis to RDS_LOGIN_EVENTS and costs about three times as much on top. Each one left out is turned off."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([for option in var.guardduty_feature_options : contains([
      "EC2_AGENT_MANAGEMENT",
      "ECS_FARGATE_AGENT_MANAGEMENT",
      "EKS_ADDON_MANAGEMENT",
      "RDS_DATA_RISK",
    ], option)])
    error_message = "Unknown option. See the description of guardduty_feature_options for the valid names."
  }
}

variable "guardduty_unsupported_features" {
  description = "Features that AWS refuses in a Region, as a map of Region to feature names. The module does not set them there. Without the entry the apply fails on that feature."
  type        = map(set(string))
  default     = {}
  nullable    = false
}

variable "guardduty_minimum_severity" {
  description = "Lowest GuardDuty severity that is published to the SNS topics. 4 is medium, 7 is high. Lower findings stay in the GuardDuty console. 1 publishes all."
  type        = number
  default     = 4
}

variable "guardduty_rule_name" {
  description = "Name of the EventBridge rule for findings in each GuardDuty Region"
  type        = string
  default     = "guardduty-findings"
}

variable "guardduty_topic_name" {
  description = "Name of the SNS topic for findings in each GuardDuty Region. Set it to the present name when adopting a topic, because a new name replaces the topic and drops its subscribers."
  type        = string
  default     = "guardduty-findings"
}

# An object, not a plain string: the caller usually passes the ARN of a function created in the
# same apply, and Terraform cannot decide for_each on whether an unknown string is null.
variable "guardduty_slack" {
  description = "Function that posts the findings to Slack: the lambda_function_arn output of the aws-events-to-slack module. It must be in this account and may be in another Region."
  type = object({
    lambda_function_arn = string
  })
  default = null
}
