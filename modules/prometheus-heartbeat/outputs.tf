output "sns_topic_arn" {
  description = "ARN of the heartbeat topic, for the Alertmanager SNS receiver"
  value       = aws_sns_topic.this.arn
}
