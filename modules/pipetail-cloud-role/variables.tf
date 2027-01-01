variable "external_id" {
  type        = string
  description = "External ID minted by pipetail.cloud for this account connection. Unique per connected account — copy it from the portal's Connect account flow."

  validation {
    condition     = length(var.external_id) > 0
    error_message = "external_id must be the nonempty value the portal generated for this connection."
  }
}

variable "portal_aws_account_id" {
  type        = string
  description = "AWS account ID pipetail.cloud assumes this role from"
  default     = "680177765279"

  validation {
    condition     = can(regex("^[0-9]{12}$", var.portal_aws_account_id))
    error_message = "portal_aws_account_id must be a 12-digit AWS account ID."
  }
}

variable "portal_role_names" {
  type        = list(string)
  description = "Portal IAM role names allowed to assume the scan role, with pipetail-cloud-scanner reserved for the scanner."
  default     = ["pipetail-cloud-api", "pipetail-cloud-scanner"]
  nullable    = false

  validation {
    condition = length(var.portal_role_names) > 0 && alltrue([
      for name in var.portal_role_names : can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", name))
    ])
    error_message = "portal_role_names must contain at least one IAM role name, each 1 to 64 characters long."
  }
}

variable "role_name" {
  type        = string
  description = "Name of the IAM role to create"
  default     = "pipetailCloud"
}

variable "tags" {
  type        = map(string)
  description = "Tags to apply to the IAM role"
  default     = {}
}
