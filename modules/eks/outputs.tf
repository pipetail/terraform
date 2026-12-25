output "endpoint" {
  value       = module.eks.cluster_endpoint
  description = "EKS cluster endpoint"

  precondition {
    condition     = !var.endpoint_public_access || length(var.endpoint_public_access_cidrs) > 0
    error_message = "Set endpoint_public_access_cidrs to at least one allowed CIDR when enabling public access."
  }

  precondition {
    condition     = var.endpoint_public_access || length(var.endpoint_public_access_cidrs) == 0
    error_message = "Set endpoint_public_access = true to keep public access or remove endpoint_public_access_cidrs for private access only."
  }

  precondition {
    condition     = var.enable_cluster_creator_admin_permissions || var.authentication_mode != "API" || length(local.cluster_admin_entries) > 0
    error_message = "Add an entry with AmazonEKSClusterAdminPolicy and cluster scope to access_entries before disabling enable_cluster_creator_admin_permissions, or nobody can administer the cluster."
  }
}

output "oidc_provider_arn" {
  value       = module.eks.oidc_provider_arn
  description = "EKS OIDC provider ARN"
}

output "cluster_oidc_issuer_url" {
  value       = module.eks.cluster_oidc_issuer_url
  description = "EKS OIDC issuer url"
}

output "oidc_provider" {
  value       = module.eks.oidc_provider
  description = "EKS OIDC issuer id"
}

output "worker_security_group_id" {
  value       = module.eks.node_security_group_id
  description = "Kubernetes workers VPC Security group ID"
}

output "cluster_name" {
  value       = module.eks.cluster_name
  description = "EKS Cluster name"
}

output "cluster_certificate_authority_data" {
  value       = module.eks.cluster_certificate_authority_data
  description = "EKS Cluster Cert Auth data"
}

output "worker_iam_role_names" {
  value       = { for k, v in module.eks.eks_managed_node_groups : k => v.iam_role_name }
  description = "IAM role name of each managed node group, to attach further policies to the worker nodes"
}
