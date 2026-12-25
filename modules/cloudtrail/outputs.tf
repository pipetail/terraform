output "cloudtrail_arn" {
  description = "CloudTrail ARN"
  value       = aws_cloudtrail.main.arn
}

output "s3_bucket_arn" {
  description = "CloudTrail S3 bucket ARN"
  value       = aws_s3_bucket.cloudtrail.arn
}

output "tamper_alarm_rule_arn" {
  description = "ARN of the EventBridge rule behind tamper_alarm_targets, or null when there are no targets"
  value       = one(aws_cloudwatch_event_rule.tamper[*].arn)
}
