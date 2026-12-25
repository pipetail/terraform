locals {
  topic_name = coalesce(var.name, "prometheus-heartbeat-${var.cluster_name}")
}

resource "aws_sns_topic" "this" {
  name              = local.topic_name
  kms_master_key_id = var.kms_key_id

  lifecycle {
    precondition {
      condition     = length(local.topic_name) <= 256
      error_message = "The SNS topic name exceeds 256 characters. Set name to a shorter name unique to this cluster."
    }
  }
}

resource "aws_iam_role_policy" "publish" {
  count = var.alertmanager_role_name == null ? 0 : 1

  name = var.role_policy_name
  role = var.alertmanager_role_name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "sns:Publish"
        Resource = aws_sns_topic.this.arn
      },
    ]
  })
}

resource "aws_cloudwatch_metric_alarm" "this" {
  alarm_name        = coalesce(var.alarm_name, local.topic_name)
  alarm_description = "Alertmanager in cluster ${var.cluster_name} stopped publishing to SNS topic ${local.topic_name}, so no Prometheus alert from the cluster is delivered. Check the Prometheus and Alertmanager pods, then the Alertmanager log for SNS publish errors."

  namespace   = "AWS/SNS"
  metric_name = "NumberOfMessagesPublished"
  dimensions = {
    TopicName = aws_sns_topic.this.name
  }

  statistic           = "Sum"
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  period              = var.period
  evaluation_periods  = var.evaluation_periods
  # SNS omits NumberOfMessagesPublished when the topic is silent, so the threshold alone misses an outage.
  treat_missing_data = "breaching"

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions
}
