output "regions" {
  description = "Regions the regional controls apply to, except GuardDuty"
  value       = local.regions
}

output "access_analyzer_arns" {
  description = "Analyzer ARN by Region"
  value       = { for region, analyzer in aws_accessanalyzer_analyzer.this : region => analyzer.arn }
}

output "guardduty_detector_ids" {
  description = "GuardDuty detector ID by Region"
  value       = { for region, detector in aws_guardduty_detector.this : region => detector.id }
}

output "guardduty_topic_arns" {
  description = "ARN of the SNS topic with GuardDuty findings by Region, for further subscribers"
  value       = { for region, topic in aws_sns_topic.guardduty_findings : region => topic.arn }
}
