output "group_name" {
  description = "Name of the group that requires MFA"
  value       = aws_iam_group.this.name
}

output "group_arn" {
  description = "ARN of the group that requires MFA"
  value       = aws_iam_group.this.arn
}
