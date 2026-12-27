# Forwards this account's AWS Health events to pipetail.cloud.
#
# The ingest key is deliberately not an input: any value Terraform passes to a connection is
# stored in plaintext in state and in saved plans. The connection is created with a placeholder
# and the real key is written directly to EventBridge with the snippet in the README. Terraform
# therefore cannot detect an unset, wrong, or rotated key; failed deliveries arriving in the
# dead-letter queue are the detection path.
#
# One instance covers exactly one Region: connections, API destinations and rules are Regional,
# and a rule can only target a destination in its own Region. Instantiate the module once per
# Region with that Region's provider.
#
# A Region-specific Health event is delivered in the Region it affects; events that are not
# Region-specific (IAM among them) are delivered only in us-east-1, so a us-east-1 instance is
# needed on top of the Regions holding resources. us-west-2 additionally receives a copy of every
# other Region's events, marked detail.backupEvent, and us-east-1 backs up us-west-2.
# https://docs.aws.amazon.com/health/latest/ug/choosing-a-region.html

locals {
  # Named in the connection and again in the README snippet that sets the key. update-connection
  # rewrites both the header name and the value, so a drift between the two would move the key to
  # a header pipetail.cloud does not read.
  ingest_key_header = "X-Pipetail-Ingest-Key"

  # EventBridge requires an API key when the connection is created.
  ingest_key_placeholder = "REPLACE_ME"

  iam_region_valid = alltrue([for region in data.aws_region.current : try(region.region, region.name) == "us-east-1"])
  iam_region_error = "Select iam-calls only in us-east-1, where EventBridge receives IAM events."

  # Both policies render the ARN as a plain string without additional patterns, so that adding the
  # input changes no existing policy. The JSON round trip lets the conditional return either type.
  rule_arns = jsondecode(length(local.patterns) == 0
    ? jsonencode(aws_cloudwatch_event_rule.this.arn)
    : jsonencode(concat(
      [aws_cloudwatch_event_rule.this.arn],
      [for rule in aws_cloudwatch_event_rule.additional : rule.arn],
    ))
  )
}

data "aws_region" "current" {
  count = contains(var.event_sets, "iam-calls") ? 1 : 0
}

data "aws_caller_identity" "current" {}

resource "aws_cloudwatch_event_connection" "this" {
  name               = var.name
  description        = "API key for sending AWS Health events to pipetail.cloud"
  authorization_type = "API_KEY"

  auth_parameters {
    api_key {
      key   = local.ingest_key_header
      value = local.ingest_key_placeholder
    }
  }

  # The real key is written outside Terraform. Without this, every apply would push the
  # placeholder back over it and silently stop authenticating.
  lifecycle {
    ignore_changes = [auth_parameters]
  }
}

resource "aws_cloudwatch_event_api_destination" "this" {
  name                             = var.name
  description                      = "POST AWS Health events to pipetail.cloud"
  invocation_endpoint              = var.api_endpoint
  http_method                      = "POST"
  connection_arn                   = aws_cloudwatch_event_connection.this.arn
  invocation_rate_limit_per_second = var.invocation_rate_limit_per_second
}

resource "aws_cloudwatch_event_rule" "this" {
  name          = var.name
  description   = "Forward AWS Health events to pipetail.cloud"
  event_pattern = jsonencode({ source = ["aws.health"] })

  lifecycle {
    precondition {
      condition     = length(setintersection(var.event_sets, keys(var.additional_event_patterns))) == 0
      error_message = "Remove duplicate keys from event_sets or additional_event_patterns. Each key can appear in only one."
    }

    precondition {
      condition     = local.iam_region_valid
      error_message = local.iam_region_error
    }
  }
}

resource "aws_cloudwatch_event_rule" "additional" {
  for_each = local.patterns

  name          = each.key == local.read_key ? "pipetail-cloud-root-read-only-calls" : "${var.name}-${each.key}"
  state         = each.key == local.read_key ? "ENABLED_WITH_ALL_CLOUDTRAIL_MANAGEMENT_EVENTS" : null
  description   = "Forward ${each.key} events to pipetail.cloud"
  event_pattern = each.value

  lifecycle {
    precondition {
      condition     = each.key != "iam-calls" || local.iam_region_valid
      error_message = local.iam_region_error
    }
  }
}

resource "aws_iam_role" "invoke" {
  name_prefix = "${var.name}-"
  description = "Lets EventBridge invoke the pipetail.cloud AWS Health API destination"

  # The SourceArn/SourceAccount conditions stop any other principal in the account from passing
  # this role to a rule of its own and posting arbitrary payloads through the stored connection
  # credential (cross-service confused deputy).
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sts:AssumeRole"
        Condition = {
          StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id }
          ArnLike      = { "aws:SourceArn" = local.rule_arns }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "invoke" {
  name = "invoke-api-destination"
  role = aws_iam_role.invoke.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "events:InvokeApiDestination"
        Resource = aws_cloudwatch_event_api_destination.this.arn
      }
    ]
  })
}

resource "aws_sqs_queue" "dlq" {
  count = var.create_dlq ? 1 : 0

  name = "${var.name}-dlq"

  # 14 days, the SQS maximum. Once EventBridge moves an event here it stops retrying, so this copy
  # is the only one left. Read the queue before the retention runs out.
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue_policy" "dlq" {
  count = var.create_dlq ? 1 : 0

  queue_url = aws_sqs_queue.dlq[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.dlq[0].arn
        Condition = {
          ArnEquals = { "aws:SourceArn" = local.rule_arns }
        }
      }
    ]
  })
}

resource "aws_cloudwatch_event_target" "this" {
  # No input transformer: pipetail.cloud reads the EventBridge envelope as AWS sends it.
  rule      = aws_cloudwatch_event_rule.this.name
  target_id = var.target_id
  arn       = aws_cloudwatch_event_api_destination.this.arn
  role_arn  = aws_iam_role.invoke.arn

  # EventBridge's default retries a failing delivery for 24 hours. An hour rides out a blip; past
  # that the event lands in the dead-letter queue while it is still current.
  retry_policy {
    maximum_event_age_in_seconds = 3600
    maximum_retry_attempts       = 185
  }

  dynamic "dead_letter_config" {
    for_each = var.create_dlq ? [1] : []

    content {
      arn = aws_sqs_queue.dlq[0].arn
    }
  }
}

resource "aws_cloudwatch_event_target" "additional" {
  for_each = aws_cloudwatch_event_rule.additional

  # Setting target_id on a root read target with a generated ID forces replacement.
  rule      = each.value.name
  target_id = each.key == local.read_key ? null : var.target_id
  arn       = aws_cloudwatch_event_api_destination.this.arn
  role_arn  = aws_iam_role.invoke.arn

  retry_policy {
    maximum_event_age_in_seconds = 3600
    maximum_retry_attempts       = 185
  }

  dynamic "dead_letter_config" {
    for_each = var.create_dlq ? [1] : []

    content {
      arn = aws_sqs_queue.dlq[0].arn
    }
  }
}
