mock_provider "aws" {
  override_during = plan

  mock_resource "aws_sns_topic" {
    defaults = {
      arn = "arn:aws:sns:eu-west-1:123456789012:prometheus-heartbeat"
    }
  }
}

variables {
  cluster_name  = "example"
  alarm_actions = ["arn:aws:sns:eu-west-1:123456789012:cloudwatch-alarms"]
}

run "fires_when_the_publishes_stop" {
  command = plan

  assert {
    condition     = aws_cloudwatch_metric_alarm.this.treat_missing_data == "breaching"
    error_message = "A silent topic sends no datapoint, so missing data must count as a breach."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.this.namespace == "AWS/SNS" &&
      aws_cloudwatch_metric_alarm.this.metric_name == "NumberOfMessagesPublished" &&
      aws_cloudwatch_metric_alarm.this.dimensions == tomap({ TopicName = "prometheus-heartbeat" }) &&
      aws_cloudwatch_metric_alarm.this.comparison_operator == "LessThanThreshold" &&
      aws_cloudwatch_metric_alarm.this.threshold == 1
    )
    error_message = "The alarm must watch the publishes to the heartbeat topic."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.this.period == 300 && aws_cloudwatch_metric_alarm.this.evaluation_periods == 3
    error_message = "One missed publish must not fire the alarm."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.this.alarm_actions == toset(["arn:aws:sns:eu-west-1:123456789012:cloudwatch-alarms"]) &&
      aws_cloudwatch_metric_alarm.this.ok_actions == toset(["arn:aws:sns:eu-west-1:123456789012:cloudwatch-alarms"])
    )
    error_message = "The same target must hear about the silence and about the recovery."
  }

  assert {
    condition     = strcontains(aws_cloudwatch_metric_alarm.this.alarm_description, "cluster example")
    error_message = "The alarm text must name the cluster."
  }

  assert {
    condition     = length(aws_iam_role_policy.publish) == 0
    error_message = "Without a role name the module must not touch IAM."
  }
}

run "lets_only_the_given_role_publish" {
  command = plan

  variables {
    alertmanager_role_name = "example-alertmanager"
  }

  assert {
    condition = aws_iam_role_policy.publish[0].role == "example-alertmanager" && jsondecode(aws_iam_role_policy.publish[0].policy).Statement == [{
      Effect   = "Allow"
      Action   = "sns:Publish"
      Resource = "arn:aws:sns:eu-west-1:123456789012:prometheus-heartbeat"
    }]
    error_message = "The role must be able to publish to the heartbeat topic and do nothing else."
  }
}

run "keeps_an_existing_alarm_name" {
  command = plan

  variables {
    alarm_name = "prometheus-heartbeat-missing"
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.this.alarm_name == "prometheus-heartbeat-missing" && aws_sns_topic.this.name == "prometheus-heartbeat"
    error_message = "The alarm must be able to have a name of its own."
  }
}

run "rejects_an_alarm_that_tells_nobody" {
  command = plan

  variables {
    alarm_actions = []
  }

  expect_failures = [var.alarm_actions]
}
