data "aws_caller_identity" "current" {}

data "aws_region" "current" {
  region = var.region
}

locals {
  region = data.aws_region.current.region

  function_region = split(":", var.lambda_function_arn)[3]
  function_name   = split(":", var.lambda_function_arn)[6]

  # Alarm messages carry no "Event ID", so without the second branch the filter drops them all.
  filter_policy = length(var.rds_event_ids) == 0 ? null : jsonencode({
    "$or" = [
      { "Event ID" = [for id in var.rds_event_ids : { suffix = id }] },
      { "AlarmName" = [{ exists = true }] },
    ]
  })
}

resource "aws_sns_topic" "this" {
  #checkov:skip=CKV_AWS_26:The aws/sns key does not admit CloudWatch or RDS as publishers, so encryption needs the key in kms_key_arn
  region            = var.region
  name              = var.name
  kms_master_key_id = var.kms_key_arn
}

resource "aws_sns_topic_policy" "this" {
  region = var.region
  arn    = aws_sns_topic.this.arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowPublishers"
        Effect    = "Allow"
        Principal = { Service = var.publisher_services }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.this.arn
        Condition = {
          StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id }
        }
      },
    ]
  })
}

resource "aws_lambda_permission" "this" {
  region        = local.function_region
  statement_id  = coalesce(var.lambda_statement_id, substr("AllowSNS-${local.region}-${var.name}", 0, 100))
  action        = "lambda:InvokeFunction"
  function_name = local.function_name
  principal     = var.sns_service_principal
  source_arn    = aws_sns_topic.this.arn
}

resource "aws_sns_topic_subscription" "lambda" {
  region              = var.region
  topic_arn           = aws_sns_topic.this.arn
  protocol            = "lambda"
  endpoint            = var.lambda_function_arn
  filter_policy       = local.filter_policy
  filter_policy_scope = local.filter_policy == null ? null : "MessageBody"

  depends_on = [aws_lambda_permission.this]
}

resource "aws_db_event_subscription" "this" {
  for_each = var.rds_event_subscriptions

  region           = var.region
  name             = coalesce(each.value.name, "${var.name}-${each.key}")
  sns_topic        = aws_sns_topic.this.arn
  source_type      = each.value.source_type
  source_ids       = each.value.source_ids
  event_categories = each.value.event_categories

  depends_on = [aws_sns_topic_policy.this]
}
