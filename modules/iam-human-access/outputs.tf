output "admin_role_arn" {
  description = "ARN of the admin role, null without admin_user_arns"
  value       = one(aws_iam_role.admin[*].arn)
}

output "power_user_role_arn" {
  description = "ARN of the power-user role, null without power_user_arns"
  value       = one(aws_iam_role.power_user[*].arn)
}

output "break_glass_role_arn" {
  description = "ARN of the break-glass role, null without break_glass_user_arns"
  value       = one(aws_iam_role.break_glass[*].arn)
}

output "mfa_group_name" {
  description = "Name of the group that requires MFA, null without mfa_user_names"
  value       = one(aws_iam_group.mfa_required[*].name)
}
