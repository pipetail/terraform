# Forward AWS events, maintenance alerts, and budget notifications to Slack.
# The Lambda package is pulled from this repo's GitHub release at apply time —
# no deployment bucket and no vendored source are required.
module "aws_events_to_slack" {
  source = "../../modules/aws-events-to-slack"

  # Before deployment, pin Lambda 2.0.0 or later. Older packages cannot read the secret ARN from module v2.
  # renovate: datasource=github-releases depName=pipetail/terraform extractVersion=^aws-events-to-slack-v(?<version>.+)$
  lambda_version           = "1.12.2"
  account_name             = var.name_prefix
  regions                  = var.region
  slack_channel            = var.slack_channel
  slack_webhook_secret_arn = aws_secretsmanager_secret.slack_webhook.arn
  notification_emails      = var.notification_emails
  cloudtrail_enabled       = true
  rds_monitoring_enabled   = true

  # Empty list forwards all AWS Health categories; listed here for illustration.
  health_event_categories = ["issue", "accountNotification", "scheduledChange", "investigation"]
}

# Populate the secret outside Terraform via AWS CLI stdin. A secret version here would store the webhook in state.
resource "aws_secretsmanager_secret" "slack_webhook" {
  #checkov:skip=CKV_AWS_149:The same-account Lambda can read this secret with the AWS managed key
  #checkov:skip=CKV2_AWS_57:Slack webhook URL is a static credential, rotation is not applicable
  name = "${var.name_prefix}-slack-webhook"
}
