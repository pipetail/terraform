module "health_ingest" {
  source = "../../modules/pipetail-cloud-health-ingest"
}

# Forward AWS events, maintenance alerts, and budget notifications to Slack.
# The Lambda package is pulled from this repo's GitHub release at apply time —
# no deployment bucket and no vendored source are required.
module "aws_events_to_slack" {
  source = "../../modules/aws-events-to-slack"

  lambda_version           = jsondecode(file("${path.root}/../../src/aws-events-to-slack/package.json")).version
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

# Send the JSON value to the AWS CLI on stdin outside Terraform so state holds only secret metadata.
resource "aws_secretsmanager_secret" "slack_webhook" {
  #checkov:skip=CKV_AWS_149:The default Secrets Manager key supports this same-account example
  #checkov:skip=CKV2_AWS_57:Slack webhook URL is a static credential, rotation is not applicable
  name = "${var.name_prefix}-slack-webhook"
}
