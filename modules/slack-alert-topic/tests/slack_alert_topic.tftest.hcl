mock_provider "aws" {
  override_during = plan

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-west-1"
    }
  }

  mock_resource "aws_sns_topic" {
    defaults = {
      arn = "arn:aws:sns:us-west-1:123456789012:cloudwatch-alarms"
    }
  }
}

variables {
  lambda_function_arn = "arn:aws:lambda:eu-west-1:123456789012:function:aws-events-to-slack"
}

run "feeds_a_function_in_another_region" {
  command = plan

  variables {
    region = "us-west-1"
  }

  assert {
    condition     = aws_sns_topic.this.region == "us-west-1" && aws_sns_topic_subscription.lambda.region == "us-west-1" && aws_sns_topic_policy.this.region == "us-west-1"
    error_message = "The topic, its policy and its subscription must be in the Region the caller names."
  }

  assert {
    condition     = aws_lambda_permission.this.region == "eu-west-1" && aws_lambda_permission.this.function_name == "aws-events-to-slack"
    error_message = "The permission must be created in the function's own Region."
  }

  assert {
    condition     = aws_lambda_permission.this.statement_id == "AllowSNS-us-west-1-cloudwatch-alarms"
    error_message = "The statement ID must differ per Region, since all topics share one function."
  }

  assert {
    condition     = aws_lambda_permission.this.principal == "sns.amazonaws.com" && aws_lambda_permission.this.source_arn == aws_sns_topic.this.arn
    error_message = "Only this topic may invoke the function through the permission."
  }

  assert {
    condition     = aws_sns_topic_subscription.lambda.endpoint == var.lambda_function_arn && aws_sns_topic_subscription.lambda.filter_policy == null
    error_message = "Without rds_event_ids every message must reach the function."
  }
}

run "admits_only_alarms_and_rds_of_this_account" {
  command = plan

  assert {
    condition = jsondecode(aws_sns_topic_policy.this.policy).Statement == [{
      Sid       = "AllowPublishers"
      Effect    = "Allow"
      Principal = { Service = ["cloudwatch.amazonaws.com", "events.rds.amazonaws.com"] }
      Action    = "sns:Publish"
      Resource  = "arn:aws:sns:us-west-1:123456789012:cloudwatch-alarms"
      Condition = { StringEquals = { "aws:SourceAccount" = "123456789012" } }
    }]
    error_message = "The topic policy must name the two services and this account only."
  }

  assert {
    condition     = length(aws_db_event_subscription.this) == 0 && aws_sns_topic.this.kms_master_key_id == null
    error_message = "RDS event subscriptions and a customer managed key must be opt-in."
  }
}

run "subscribes_to_rds_events" {
  command = plan

  variables {
    name = "db-monitoring"
    rds_event_subscriptions = {
      instances = { source_type = "db-instance", event_categories = ["failover", "maintenance"] }
      clusters  = { name = "existing-name", source_type = "db-cluster" }
    }
  }

  assert {
    condition = (
      aws_db_event_subscription.this["instances"].name == "db-monitoring-instances" &&
      toset(aws_db_event_subscription.this["instances"].event_categories) == toset(["failover", "maintenance"]) &&
      aws_db_event_subscription.this["instances"].sns_topic == aws_sns_topic.this.arn
    )
    error_message = "An RDS event subscription must publish the chosen categories to the topic."
  }

  assert {
    condition     = aws_db_event_subscription.this["clusters"].name == "existing-name"
    error_message = "An existing subscription must be able to keep its name."
  }
}

run "filters_rds_events_and_keeps_alarms" {
  command = plan

  variables {
    rds_event_ids = ["RDS-EVENT-0049", "RDS-EVENT-0065"]
  }

  assert {
    condition = jsondecode(aws_sns_topic_subscription.lambda.filter_policy) == {
      "$or" = [
        { "Event ID" = [{ suffix = "RDS-EVENT-0049" }, { suffix = "RDS-EVENT-0065" }] },
        { "AlarmName" = [{ exists = true }] },
      ]
    }
    error_message = "The filter must pass the listed RDS events and every CloudWatch alarm."
  }

  assert {
    condition     = aws_sns_topic_subscription.lambda.filter_policy_scope == "MessageBody"
    error_message = "RDS puts the event ID in the message body, so the filter must read the body."
  }
}

run "keeps_an_existing_permission" {
  command = plan

  variables {
    lambda_statement_id   = "AllowExistingSNS"
    sns_service_principal = "sns.me-central-1.amazonaws.com"
  }

  assert {
    condition     = aws_lambda_permission.this.statement_id == "AllowExistingSNS" && aws_lambda_permission.this.principal == "sns.me-central-1.amazonaws.com"
    error_message = "The statement ID and the Regional SNS principal must be configurable."
  }
}

run "fits_a_long_topic_name_into_the_statement_id" {
  command = plan

  variables {
    name = join("", [for i in range(120) : "a"])
  }

  assert {
    condition     = length(aws_sns_topic.this.name) == 120 && length(aws_lambda_permission.this.statement_id) == 100
    error_message = "SNS allows 256 characters in a topic name and Lambda 100 in a statement ID."
  }
}

run "rejects_a_qualified_function_arn" {
  command = plan

  variables {
    lambda_function_arn = "arn:aws:lambda:eu-west-1:123456789012:function:aws-events-to-slack:live"
  }

  expect_failures = [var.lambda_function_arn]
}

run "rejects_an_unknown_event_id_format" {
  command = plan

  variables {
    rds_event_ids = ["0049"]
  }

  expect_failures = [var.rds_event_ids]
}
