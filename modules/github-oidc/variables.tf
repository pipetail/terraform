variable "repository_name" {
  type        = string
  description = "Github org and repository name (full path) to be allowed in OIDC"
  default     = ""
}

variable "allowed_subjects" {
  type        = list(string)
  description = "Exact OIDC `sub` claims allowed to assume the role, e.g. `repo:org/repo:ref:refs/heads/master`, `repo:org/repo:pull_request`, `repo:org/repo:environment:prod`. Matched with StringEquals, so wildcards are not honoured. Defaults to the repository's master branch only."
  default     = null
}

variable "job_workflow_refs" {
  type        = list(string)
  description = "Exact OIDC `job_workflow_ref` values for the apply role (StringEquals). Null omits the workflow check."
  default     = null

  validation {
    condition = var.job_workflow_refs == null ? true : length(var.job_workflow_refs) > 0 && alltrue([
      for ref in var.job_workflow_refs : can(regex("^[^*?]+@[^*?]+$", ref))
    ])
    error_message = "Set job_workflow_refs to null or a non-empty list of workflow@ref values without * or ?."
  }
}

variable "managed_policy_arns" {
  type        = list(any)
  description = "IAM Managed Policy ARNs to be attached to the created IAM Role"
  default     = []
}

variable "role_name" {
  type        = string
  description = "IAM Role name to be created"
  default     = "github_actions"
}

variable "default_branch" {
  type        = string
  description = "The repository's default branch. The admin role trusts only this branch unless `allowed_subjects` is set, and the plan role trusts it besides pull requests."
  default     = "master"
}

variable "create_oidc_provider" {
  type        = bool
  description = "Create the GitHub OIDC identity provider. Set to false when the account already has one (an account holds one provider per URL), so this module looks it up instead."
  default     = true
}

variable "enable_plan_role" {
  type        = bool
  description = "Create a read-only role for `terraform plan`, trusted by pull requests and the default branch, so the admin role can stay limited to the default branch."
  default     = false
}

variable "plan_role_name" {
  type        = string
  description = "Name of the read-only plan IAM Role"
  default     = "github_actions_plan"
}

variable "plan_allowed_subjects" {
  type        = list(string)
  description = "Exact OIDC `sub` claims allowed to assume the plan role, matched with StringEquals. Defaults to the repository's pull requests and default branch."
  default     = null
}

variable "plan_job_workflow_refs" {
  type        = list(string)
  description = "OIDC `job_workflow_ref` patterns for the plan role (StringLike). Null omits the workflow check."
  default     = null

  validation {
    condition = var.plan_job_workflow_refs == null ? true : length(var.plan_job_workflow_refs) > 0 && alltrue([
      for ref in var.plan_job_workflow_refs : can(regex("^[^*].*@.+$", ref))
    ])
    error_message = "Set plan_job_workflow_refs to null or a non-empty list of workflow@ref patterns that do not start with *."
  }
}

variable "terraform_state_bucket_arns" {
  type        = list(string)
  description = "ARNs of the S3 buckets holding the Terraform state. The plan role gets read access to them and may write only `*.tflock` lock files."
  default     = []
}

variable "terraform_lock_table_arns" {
  type        = list(string)
  description = "ARNs of the DynamoDB state lock tables, when the backend locks with one. The plan role may take and release locks in them."
  default     = []
}

variable "plan_secret_arns" {
  type        = list(string)
  description = "Secrets Manager secret ARNs whose values the plan has to read (ReadOnlyAccess does not include secretsmanager:GetSecretValue)."
  default     = []
}

variable "plan_kms_key_arns" {
  type        = list(string)
  description = "KMS key ARNs the plan role may decrypt and generate data keys with (an SSE-KMS state bucket needs both to write a lock file), e.g. the state bucket's key or the key of a secret in `plan_secret_arns`."
  default     = []
}

variable "plan_deny_data_reads" {
  type        = bool
  description = "Deny the plan role the stored data that ReadOnlyAccess can read: secret values, SecureString parameters, S3 objects, table items, log events, database logs, queued messages, and command and console output. State objects, lock tables, `plan_secret_arns`, `plan_ssm_parameter_arns` and `plan_object_arns` stay readable. A plan that reads anything else fails."
  default     = false
}

variable "plan_state_object_arns" {
  type        = list(string)
  description = "ARNs of the state objects the plan reads, e.g. `arn:aws:s3:::example-terraform-state/infrastructure`. Set it with `plan_deny_data_reads` when the state bucket also holds states of others. Null means every object in `terraform_state_bucket_arns`."
  default     = null

  validation {
    condition     = var.plan_state_object_arns == null ? true : length(var.plan_state_object_arns) > 0
    error_message = "Set plan_state_object_arns to null or a non-empty list of object ARNs."
  }
}

variable "plan_object_arns" {
  type        = list(string)
  description = "ARNs of further S3 objects the plan reads when `plan_deny_data_reads` is true, e.g. those behind `aws_s3_object` resources and data sources."
  default     = []
}

variable "plan_ssm_parameter_arns" {
  type        = list(string)
  description = "ARNs of the SecureString parameters the plan decrypts when `plan_deny_data_reads` is true. A refresh of an `aws_ssm_parameter` resource or data source decrypts its value."
  default     = []
}

variable "plan_denied_actions" {
  type        = list(string)
  description = "Further actions denied to the plan role when `plan_deny_data_reads` is true, e.g. `lambda:GetFunction` if the configuration manages no Lambda function."
  default     = []
}
