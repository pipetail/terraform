variable "admin_role_name" {
  type        = string
  description = "Name of the admin role"
  default     = "admin"
}

variable "admin_user_arns" {
  type        = list(string)
  description = "ARNs of the IAM users who may assume the admin role with MFA. An empty list creates no role."
  default     = []

  validation {
    condition     = alltrue([for arn in var.admin_user_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:user/[^*?]+$", arn))])
    error_message = "Name each IAM user by ARN. The account root would let in anybody who may call sts:AssumeRole, and a role session never carries MFA."
  }
}

variable "power_user_role_name" {
  type        = string
  description = "Name of the power-user role"
  default     = "power-user"
}

variable "power_user_arns" {
  type        = list(string)
  description = "ARNs of the IAM users who may assume the power-user role with MFA. An empty list creates no role."
  default     = []

  validation {
    condition     = alltrue([for arn in var.power_user_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:user/[^*?]+$", arn))])
    error_message = "Name each IAM user by ARN. The account root would let in anybody who may call sts:AssumeRole, and a role session never carries MFA."
  }
}

variable "power_user_policy_arns" {
  type        = list(string)
  description = "Managed policies of the power-user role. The denies of the module apply on top."
  default = [
    "arn:aws:iam::aws:policy/PowerUserAccess",
    "arn:aws:iam::aws:policy/IAMReadOnlyAccess",
  ]
}

variable "power_user_reads_secrets" {
  type        = bool
  description = "Let the power-user role read the values of Secrets Manager secrets"
  default     = false
}

variable "power_user_assumable_role_arns" {
  type        = list(string)
  description = "Roles the power-user role may assume. Every other role is denied, because one that trusts the whole account could lead to admin rights."
  default     = []
}

variable "terraform_state_bucket_arns" {
  type        = list(string)
  description = "ARNs of the S3 buckets with Terraform state. The power-user role is denied access to them, because state holds secrets in plain text and a changed state steers the next apply."
  default     = []
}

variable "max_session_duration" {
  type        = number
  description = "Longest session of the admin and power-user roles in seconds. A break-glass session lasts at most one hour."
  default     = 3600

  validation {
    condition     = var.max_session_duration >= 3600 && var.max_session_duration <= 43200
    error_message = "IAM accepts 3600 to 43200 seconds."
  }
}

variable "break_glass_role_name" {
  type        = string
  description = "Name of the break-glass role"
  default     = "break-glass"
}

variable "break_glass_user_arns" {
  type        = list(string)
  description = "ARNs of the IAM users who may assume the break-glass role with MFA. An empty list creates no role. Needs cloudtrail_log_group_name and alarm_topic_arns."
  default     = []

  validation {
    condition     = alltrue([for arn in var.break_glass_user_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:user/[^*?]+$", arn))])
    error_message = "Name each IAM user by ARN. The account root would let in anybody who may call sts:AssumeRole, and a role session never carries MFA."
  }
}

variable "cloudtrail_log_group_name" {
  type        = string
  description = "CloudWatch log group of a multi-region CloudTrail trail with management events, in the region of the module. The break-glass alarm reads it."
  default     = null
}

variable "alarm_topic_arns" {
  type        = list(string)
  description = "SNS topics that get the break-glass alarm. CloudWatch must be allowed to publish to them."
  default     = []
}

variable "mfa_group_name" {
  type        = string
  description = "Name of the group that requires MFA"
  default     = "mfa-required"
}

variable "mfa_user_names" {
  type        = list(string)
  description = "Names of the IAM users in the group that requires MFA. The list is the whole membership, so an apply removes a user added by hand. An empty list creates no group. Never add an automation user when mfa_covers_access_keys is true."
  default     = []
}

variable "mfa_covers_access_keys" {
  type        = bool
  description = "Also refuse requests signed with an access key and no MFA. False limits the rule to console sessions and leaves scripts with a plain access key alone."
  default     = false
}

variable "mfa_protected_role_arns" {
  type        = list(string)
  description = "Further roles, such as those in other accounts, that group members may assume with an access key and an MFA code. The trust policy of each must require aws:MultiFactorAuthPresent. The roles of this module are always included. Only used when mfa_covers_access_keys is true."
  default     = []
}
