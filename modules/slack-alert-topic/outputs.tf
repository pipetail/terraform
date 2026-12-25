output "sns_topic_arn" {
  description = "ARN of the topic, for alarm_actions and ok_actions"
  value       = aws_sns_topic.this.arn

  depends_on = [aws_sns_topic_policy.this]
}
