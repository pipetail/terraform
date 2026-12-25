# aws-events-to-slack

Forwards AWS events, maintenance alerts, and budget notifications to Slack via a small
Node.js Lambda. The module wires up the Lambda and its event sources:

- **AWS Health** events (EventBridge), with configurable category filtering.
- **Daily scheduled check** for pending maintenance, engine and EKS versions near the end of support,
  expiring certificates, stale AMIs/snapshots, old IAM access keys, and unused savings plans.
- **Budget & cost-anomaly** alerts (SNS + Cost Explorer anomaly monitor).
- **CloudTrail** security API calls and console logins (optional).
- **RDS** event notifications (optional).
- **AWS Backup** jobs that failed, were aborted or expired (optional).
- A **CloudWatch error alarm** on the Lambda, delivered to SNS email subscribers.

## Lambda distribution

The Lambda package is **not** vendored in consumer repos and there is **no S3 deployment
bucket**. Each tagged release of this repository publishes a reproducible
`aws-events-to-slack-<version>.zip` (plus its `.b64sha256`) as a GitHub release asset.
At apply time the module downloads the pinned `var.lambda_version` artifact and deploys it
directly as the function package. Set `lambda_version` to the released version and that is
the only artifact a consumer needs to track.

```hcl
module "aws_events_to_slack" {
  source = "github.com/pipetail/terraform//modules/aws-events-to-slack?ref=aws-events-to-slack-v2.3.0"

  lambda_version           = "2.3.0"
  account_name             = "my-account"
  regions                  = "eu-west-1"
  slack_channel            = "#aws-health"
  slack_webhook_secret_arn = "arn:aws:secretsmanager:eu-west-1:123456789012:secret:aws-events-to-slack-AbCdEf"
}
```

[examples/05-aws-complete](../../examples/05-aws-complete/events.tf) deploys the module as part
of a full account setup.

Requires `curl` to be available wherever Terraform applies (CI runners and most workstations
already have it).

## AWS Health regions

AWS Health delivers events for global services (IAM, CloudFront, Route 53, ...) to
`us-east-1`, while regional events arrive in their own region. To capture the global ones,
deploy a second, Health-only instance through a `us-east-1` aliased provider with
`create_account_global_resources = false` and a distinct `name`.

## IAM calls and console logins

`cloudtrail_enabled = true` creates its rules in the region of the module. EventBridge delivers a
CloudTrail event only in the region that recorded it:

- [IAM calls](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-concepts.html) such as `CreateAccessKey` are recorded in `us-east-1`.
- [Console logins](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-event-reference-aws-console-sign-in-events.html) are recorded in `us-east-1`, `us-east-2` or `us-west-2` for the root user. For an IAM user
  the global endpoint records them in `us-east-1`, `us-east-2`, `eu-north-1` or `ap-southeast-2`, and
  a regional endpoint in its own region.

An instance in any other region reports none of them. `cloudtrail_forward_regions` forwards both
kinds to the region of the module:

```hcl
cloudtrail_enabled         = true
cloudtrail_forward_regions = ["us-east-1", "us-east-2", "us-west-2", "eu-north-1", "ap-southeast-2"]
```

The events need a CloudTrail trail that logs management events in these regions. Remove any rule of
your own that forwards the same events, or each arrives twice.

A second instance of this module with `cloudtrail_enabled` in a forwarded region posts each of these
events twice, once from its own region and once from here. Leave that region out of
`cloudtrail_forward_regions`, or turn `cloudtrail_enabled` off in the second instance.

## Extended events

`cloudtrail_extended_events_enabled = true` adds a rule for calls that often start or hide an
attack:

- identities: the trust policy of a role, inline and group policies, policy versions, group
  membership, passwords, MFA devices, and new OIDC and SAML providers
- data: deletion of databases, database and EBS snapshots, backups, secrets and buckets, sharing of
  a snapshot, and a database that loses its deletion protection
- controls: KMS key policies and deletion, the event selectors of a trail, and the policy,
  public access block, versioning, lifecycle and object lock of a bucket

The rule sees data calls only in the region of the module. IAM calls also need
`cloudtrail_forward_regions`. Every matching call is reported, whoever makes it, so an apply that
changes such a resource sends messages too, and so can a tool that deletes old snapshots on a
schedule.

## AWS Backup failures

`backup_failures_enabled = true` posts every backup and copy job of the region that ended without a
recovery point. A plan that starts no job at all sends no event, so this does not replace a check of
the age of the newest recovery point.

## Version support dates

The daily check reads the support dates of EKS versions and of RDS and Aurora major versions from
AWS and warns 6 months before standard support ends. After that date AWS charges extended support,
or upgrades by itself if extended support is off for the resource or, as for MariaDB, does not
exist. In EU (Ireland) extended support adds 0.50 USD an hour per EKS cluster
([price list](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonEKS/current/eu-west-1/index.json))
and 0.112 USD per vCPU-hour for PostgreSQL in the first two years
([price list](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonRDS/current/eu-west-1/index.json)).

| What | Reported |
|---|---|
| Standard or extended support ends in more than 14 days | Mondays |
| Standard or extended support ends within 14 days | every run |
| Support has ended | Mondays |
| Check error: a version without dates, or a refused AWS call | Mondays |

"Mondays" means the runs on a Monday (UTC), so keep one in `daily_check_schedule`. After a
deploy on another day Slack shows only what ends within 14 days until the next Monday. On the other
days the log of the Lambda gives the number of check errors.

ElastiCache has no API for these dates, so the Lambda carries the
[published schedule](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/extended-support-versions.html).
Not reported are Redis OSS 7 and Valkey, for which AWS lists no date, and DocumentDB and Neptune,
which this check does not cover.

## Slack credentials

`slack_webhook_secret_arn` is the ARN of an externally-managed Secrets Manager secret holding a
`WEBHOOK_URL` key and, optionally, a `SLACK_BOT_TOKEN` key. The secret is created and owned outside
this module. When a bot token and `slack_channel` are present the function posts via
`chat.postMessage`, otherwise it falls back to the incoming webhook.

For v2, create and populate the JSON secret outside Terraform. Pass its full ARN, including
the six-character suffix, as `slack_webhook_secret_arn`. A secret name no longer works.
Set `slack_webhook_kms_key_arn` if the secret uses a customer managed key.
Upgrade the module ref and `lambda_version` together to matching 2.x releases, then rotate the
webhook and any bot token because older state versions can retain both.

Lambda reads the secret in its owning region and caches it for five minutes.
After a webhook returns HTTP 403 or 404, the next post fetches the secret again.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.3.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.58.0, < 7.0.0 |
| <a name="requirement_http"></a> [http](#requirement\_http) | >= 3.0, < 4.0.0 |
| <a name="requirement_null"></a> [null](#requirement\_null) | >= 3.0, < 4.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.58.0, < 7.0.0 |
| <a name="provider_http"></a> [http](#provider\_http) | >= 3.0, < 4.0.0 |
| <a name="provider_null"></a> [null](#provider\_null) | >= 3.0, < 4.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_ce_anomaly_monitor.cost](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ce_anomaly_monitor) | resource |
| [aws_ce_anomaly_subscription.cost](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ce_anomaly_subscription) | resource |
| [aws_cloudwatch_event_rule.backup_failures](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.cloudtrail_api_calls](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.cloudtrail_console_login](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.cloudtrail_extended_events](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.cloudtrail_forward](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.daily_check](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.health_events](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_target.backup_failures](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.cloudtrail_api_calls](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.cloudtrail_console_login](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.cloudtrail_extended_events](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.cloudtrail_forward](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.daily_check](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.health_events](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_log_group.lambda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_cloudwatch_metric_alarm.lambda_errors](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_iam_role.cloudtrail_forward](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.lambda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.cloudtrail_forward](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.lambda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_kms_alias.notifications](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/kms_alias) | resource |
| [aws_kms_key.notifications](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/kms_key) | resource |
| [aws_lambda_function.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function) | resource |
| [aws_lambda_permission.eventbridge_backup_failures](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.eventbridge_cloudtrail_api](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.eventbridge_cloudtrail_extended](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.eventbridge_cloudtrail_login](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.eventbridge_daily_check](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.eventbridge_health](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.sns_budget_alerts](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lambda_permission.sns_db_monitoring](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_sns_topic.budgets](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic) | resource |
| [aws_sns_topic.db_monitoring](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic) | resource |
| [aws_sns_topic.lambda_alerts](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic) | resource |
| [aws_sns_topic_policy.budgets](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_policy) | resource |
| [aws_sns_topic_subscription.budget_alerts_to_lambda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_subscription) | resource |
| [aws_sns_topic_subscription.db_monitoring_to_lambda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_subscription) | resource |
| [aws_sns_topic_subscription.lambda_alerts_email](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_subscription) | resource |
| [null_resource.lambda_package](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |
| [http_http.lambda_package_hash](https://registry.terraform.io/providers/hashicorp/http/latest/docs/data-sources/http) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_access_key_warning_days"></a> [access\_key\_warning\_days](#input\_access\_key\_warning\_days) | Warn when IAM access keys are older than this many days | `number` | `365` | no |
| <a name="input_account_name"></a> [account\_name](#input\_account\_name) | AWS account name for Slack notifications | `string` | n/a | yes |
| <a name="input_anomaly_threshold"></a> [anomaly\_threshold](#input\_anomaly\_threshold) | Cost anomaly threshold in USD | `string` | `"50"` | no |
| <a name="input_backup_failures_enabled"></a> [backup\_failures\_enabled](#input\_backup\_failures\_enabled) | Post AWS Backup jobs and copy jobs that failed, were aborted or expired to Slack. Covers the jobs of the region of this instance. | `bool` | `false` | no |
| <a name="input_cloudtrail_enabled"></a> [cloudtrail\_enabled](#input\_cloudtrail\_enabled) | Enable CloudTrail security event forwarding via EventBridge | `bool` | `false` | no |
| <a name="input_cloudtrail_extended_events_enabled"></a> [cloudtrail\_extended\_events\_enabled](#input\_cloudtrail\_extended\_events\_enabled) | Also report CloudTrail calls that change the trust of a role, inline policies, group membership, passwords, MFA devices and identity providers, and calls that weaken KMS keys, databases, snapshots, backups, secrets, buckets and the trail. Terraform's own applies report too. Has no effect without cloudtrail\_enabled. | `bool` | `false` | no |
| <a name="input_cloudtrail_forward_regions"></a> [cloudtrail\_forward\_regions](#input\_cloudtrail\_forward\_regions) | Regions whose IAM calls and console logins are forwarded to this region, where the rules of cloudtrail\_enabled match them. AWS records IAM calls only in us-east-1 and logins in the region of the sign-in endpoint. Has no effect without cloudtrail\_enabled. | `set(string)` | `[]` | no |
| <a name="input_create_account_global_resources"></a> [create\_account\_global\_resources](#input\_create\_account\_global\_resources) | Create account-global resources (daily scheduled check, budget/cost-anomaly SNS, Cost Explorer anomaly monitor). Set false on secondary-region instances that should only capture regional EventBridge events. | `bool` | `true` | no |
| <a name="input_daily_check_schedule"></a> [daily\_check\_schedule](#input\_daily\_check\_schedule) | EventBridge schedule expression for the daily maintenance/EOL/hygiene check | `string` | `"cron(0 9 * * ? *)"` | no |
| <a name="input_health_detail_types"></a> [health\_detail\_types](#input\_health\_detail\_types) | EventBridge detail-type values to match on AWS Health events. The default matches the standard health feed. Set to [] to drop the detail-type condition entirely and forward every AWS Health detail-type (e.g. "AWS Health Abuse Event"), which also matches rules created before this filter existed. | `list(string)` | <pre>[<br/>  "AWS Health Event"<br/>]</pre> | no |
| <a name="input_health_event_categories"></a> [health\_event\_categories](#input\_health\_event\_categories) | AWS Health event categories (eventTypeCategory) to forward. Empty list (default) forwards all categories. Valid values: issue, accountNotification, scheduledChange, investigation. | `list(string)` | `[]` | no |
| <a name="input_lambda_version"></a> [lambda\_version](#input\_lambda\_version) | Version of the published aws-events-to-slack Lambda package to deploy. Resolves to the GitHub release asset aws-events-to-slack-<version>.zip from tag aws-events-to-slack-v<version>. | `string` | n/a | yes |
| <a name="input_log_retention_days"></a> [log\_retention\_days](#input\_log\_retention\_days) | CloudWatch log group retention in days for the Lambda | `number` | `30` | no |
| <a name="input_name"></a> [name](#input\_name) | Name prefix for all created resources (function, IAM role, event rules, SNS topics). Use a distinct value per module instance to avoid collisions. | `string` | `"aws-events-to-slack"` | no |
| <a name="input_notification_emails"></a> [notification\_emails](#input\_notification\_emails) | List of emails to notify on Lambda errors | `list(string)` | `[]` | no |
| <a name="input_rds_maintenance_ignored_actions"></a> [rds\_maintenance\_ignored\_actions](#input\_rds\_maintenance\_ignored\_actions) | RDS pending maintenance action types, such as os-upgrade, that the daily check leaves out of its Slack report. A resource with only ignored actions is not listed, and no report is sent when no action is left. The empty default reports every action that has an apply date. An undated action is optional and is never reported. | `list(string)` | `[]` | no |
| <a name="input_rds_monitoring_enabled"></a> [rds\_monitoring\_enabled](#input\_rds\_monitoring\_enabled) | Enable RDS monitoring SNS topic and Lambda subscription | `bool` | `false` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Comma-separated AWS regions for multi-region checks | `string` | n/a | yes |
| <a name="input_resource_names"></a> [resource\_names](#input\_resource\_names) | Override individual resource names to match an existing deployment. Each unset field falls back to the var.name-prefixed default. | <pre>object({<br/>    daily_check_rule      = optional(string)<br/>    health_rule           = optional(string)<br/>    budgets_topic         = optional(string)<br/>    db_monitoring_topic   = optional(string)<br/>    anomaly_monitor       = optional(string)<br/>    anomaly_subscription  = optional(string)<br/>    cloudtrail_api_rule   = optional(string)<br/>    cloudtrail_login_rule = optional(string)<br/>  })</pre> | `{}` | no |
| <a name="input_slack_channel"></a> [slack\_channel](#input\_slack\_channel) | Slack channel ID to post notifications to | `string` | n/a | yes |
| <a name="input_slack_webhook_kms_key_arn"></a> [slack\_webhook\_kms\_key\_arn](#input\_slack\_webhook\_kms\_key\_arn) | Customer managed KMS key ARN for the Slack secret. Leave unset for the default Secrets Manager key. | `string` | `null` | no |
| <a name="input_slack_webhook_secret_arn"></a> [slack\_webhook\_secret\_arn](#input\_slack\_webhook\_secret\_arn) | ARN of an externally-managed Secrets Manager secret holding the webhook URL and optionally a SLACK\_BOT\_TOKEN key | `string` | n/a | yes |
| <a name="input_slack_webhook_secret_key"></a> [slack\_webhook\_secret\_key](#input\_slack\_webhook\_secret\_key) | Key inside the Secrets Manager secret holding the webhook URL. Override when the secret rotated the URL under a different key. | `string` | `"WEBHOOK_URL"` | no |
| <a name="input_thresholds_url"></a> [thresholds\_url](#input\_thresholds\_url) | Optional URL shown in budget alerts pointing to where alert thresholds are configured. When empty, the link is omitted. | `string` | `""` | no |
| <a name="input_timeout"></a> [timeout](#input\_timeout) | Lambda function timeout in seconds | `number` | `300` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_db_monitoring_sns_topic_arn"></a> [db\_monitoring\_sns\_topic\_arn](#output\_db\_monitoring\_sns\_topic\_arn) | ARN of the RDS monitoring SNS topic |
| <a name="output_lambda_function_arn"></a> [lambda\_function\_arn](#output\_lambda\_function\_arn) | ARN of the Lambda function |
| <a name="output_lambda_function_name"></a> [lambda\_function\_name](#output\_lambda\_function\_name) | Name of the Lambda function |
| <a name="output_sns_topic_arn"></a> [sns\_topic\_arn](#output\_sns\_topic\_arn) | ARN of the SNS topic for budget alerts (null when account-global resources are disabled) |
<!-- END_TF_DOCS -->
