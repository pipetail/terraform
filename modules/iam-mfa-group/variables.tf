variable "group_name" {
  type        = string
  description = "Name of the group. Pick one that the account does not have yet, also when the module replaces a group of your own."
  default     = "mfa-required"
}

variable "user_names" {
  type        = list(string)
  description = "Names of the IAM users in the group. A user who is not in the group is not covered. Never add an automation user when covers_access_keys is true."
  default     = []
}

variable "exclusive_membership" {
  type        = bool
  description = "Make user_names the whole membership, so an apply removes a user added by hand. False only adds the named users and leaves others in the group."
  default     = true
}

variable "covers_access_keys" {
  type        = bool
  description = "Also refuse requests signed with an access key and no MFA. False limits the rule to console sessions and leaves scripts with a plain access key alone."
  default     = false
}

variable "mfa_protected_role_arns" {
  type        = list(string)
  description = "Roles that members may assume with an access key and an MFA code. The trust policy of each must require aws:MultiFactorAuthPresent. Only used when covers_access_keys is true."
  default     = []
}
