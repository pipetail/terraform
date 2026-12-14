output "role_arn" {
  value       = aws_iam_role.github_actions.arn
  description = "Github Actions IAM Role ARN (the admin role, trusted by allowed_subjects)"
}

output "role_name" {
  value       = aws_iam_role.github_actions.name
  description = "Github Actions IAM Role name (the admin role)"
}

output "plan_role_arn" {
  value       = var.enable_plan_role ? aws_iam_role.plan[0].arn : null
  description = "Read-only plan IAM Role ARN, null unless enable_plan_role is true"
}

output "plan_role_name" {
  value       = var.enable_plan_role ? aws_iam_role.plan[0].name : null
  description = "Read-only plan IAM Role name, null unless enable_plan_role is true"
}

output "oidc_provider_arn" {
  value       = local.oidc_provider_arn
  description = "OIDC Provider ARN, created or looked up"
}
