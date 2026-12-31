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

variable "portal_role_name" {
  type        = string
  description = "Name of the IAM role in the portal account that assumes the scan role."
  default     = "pipetail-cloud-api"

  validation {
    condition     = can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", var.portal_role_name))
    error_message = "portal_role_name must be a single IAM role name of 1 to 64 characters."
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
