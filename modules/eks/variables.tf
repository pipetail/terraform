variable "name" {
  type        = string
  description = "EKS cluster name"
}

variable "vpc_id" {
  type        = string
  description = "ID of VPC where EKS cluster should belong to"
}

variable "control_plane_subnets" {
  type        = list(string)
  description = "AWS VPC subnets for the EKS control plane"
}

variable "k8s_version" {
  type        = string
  default     = "1.36"
  description = "EKS / Kubernetes version"
}

variable "k8s_addon_version" {
  type        = string
  default     = "1.36"
  description = "EKS addons version"
}

variable "k8s_architecture" {
  type        = string
  default     = "x86_64"
  description = "cpu architecture to use with k8s nodes"
}

// pinned explicitly rather than resolved via a most_recent data source so that
// node rollouts happen through a reviewed PR (see .github/workflows/update-bottlerocket-ami.yaml)
// instead of silently on the next apply after a new Bottlerocket release.
variable "worker_ami_id" {
  type        = string
  description = "Bottlerocket AMI ID to use for the k8s worker nodes, must match k8s_version and k8s_architecture"

  validation {
    condition     = can(regex("^ami-[0-9a-f]+$", var.worker_ami_id))
    error_message = "worker_ami_id must be a valid AMI ID, e.g. ami-08d4abbd395927beb."
  }
}

variable "kms_key_administrators" {
  type        = list(string)
  default     = []
  description = "KMS key administrators"
}

variable "worker_groups" {
  type = list(object({
    name              = string
    instance_type     = string
    asg_max_size      = number
    asg_min_size      = number
    target_group_arns = list(string)
    subnets           = list(string)
    set_taint         = bool // automatically add a taint with the nodepool name
    capacity_type     = string
  }))
  description = "k8s worker groups configuration"
}

variable "access_entries" {
  type        = any
  default     = {}
  description = "Map of EKS access entries to create (principal_arn + policy_associations)"
}

variable "authentication_mode" {
  type        = string
  default     = "API"
  nullable    = false
  description = "How IAM principals authenticate to the cluster. API uses access entries only, API_AND_CONFIG_MAP also reads the aws-auth ConfigMap. AWS allows the change from API_AND_CONFIG_MAP to API and never the way back."

  validation {
    condition     = contains(["API", "API_AND_CONFIG_MAP"], var.authentication_mode)
    error_message = "authentication_mode must be API or API_AND_CONFIG_MAP. The module creates access entries, which CONFIG_MAP does not support."
  }
}

variable "enable_cluster_creator_admin_permissions" {
  type        = bool
  default     = true
  nullable    = false
  description = "Give the identity that applies Terraform permanent cluster admin through an access entry. When false, access_entries must hold a cluster administrator, unless authentication_mode is API_AND_CONFIG_MAP and the aws-auth ConfigMap can hold one."
}

variable "allow_ingress" {
  type = map(object({
    source_security_group_id = string
    port                     = number
    protocol                 = string
  }))
  default     = {}
  description = "ingress to k8s nodes to be allowed"
}

variable "secrets_encryption_kms_key_arn" {
  type        = string
  description = "KMS Key ARN for k8s secrets encryption"
}

variable "endpoint_public_access" {
  type        = bool
  default     = false
  nullable    = false
  description = "Enable the public Kubernetes API endpoint alongside the private endpoint."
}

variable "endpoint_public_access_cidrs" {
  type        = list(string)
  default     = []
  nullable    = false
  description = "IPv4 CIDRs allowed to reach the public Kubernetes API endpoint. Public access requires at least one CIDR and excludes /0."

  validation {
    condition = alltrue([
      for cidr in var.endpoint_public_access_cidrs : try(cidrnetmask(cidr) != "0.0.0.0", false)
    ])
    error_message = "Use valid IPv4 CIDRs with a prefix length of 1 to 32."
  }
}

variable "node_group_timeouts" {
  type = object({
    create = optional(string)
    update = optional(string)
    delete = optional(string)
  })
  default     = null
  description = "Create, update and delete timeouts for every managed node group, e.g. { create = \"15m\" }. Null keeps the provider defaults. A short create timeout makes a node group whose nodes never join fail fast instead of blocking the apply."

  validation {
    condition = var.node_group_timeouts == null ? true : alltrue([
      for t in values(var.node_group_timeouts) : t == null || can(regex("^[0-9]+(s|m|h)$", t))
    ])
    error_message = "node_group_timeouts values must be durations like \"30s\", \"15m\" or \"1h\"."
  }
}
