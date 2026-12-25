# cloudtrail

Creates a multi-Region CloudTrail trail for one account, the S3 bucket it writes to, and a
CloudWatch Logs log group it also delivers to, all encrypted with the KMS key you pass in. Log
objects move to Standard-IA after 30 days and Glacier after 60, and expire after
`log_expiration_days`, 90 by default. The key
policy must let CloudTrail and CloudWatch Logs use the key; the [kms](../kms) module grants that
through `cloudtrail_trail_arns` and `cloudwatch_log_group_arn_patterns`.

For each additional trail in the same account, choose a distinct `name_prefix` for the
trail, bucket and log group. Set a distinct `cloudwatch_role_name` as well. The delivery
role defaults to `cloudtrail-cloudwatch` regardless of the prefix or Region.

## Usage

```hcl
module "cloudtrail" {
  source = "github.com/pipetail/terraform//modules/cloudtrail?ref=cloudtrail-v1.1.0"

  name_prefix = "example"
  kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:key/00000000-0000-0000-0000-000000000000"
}
```

## Protecting the log files

These controls are off by default.

```hcl
module "cloudtrail" {
  source = "github.com/pipetail/terraform//modules/cloudtrail?ref=cloudtrail-v1.1.0"

  name_prefix = "example"
  kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:key/00000000-0000-0000-0000-000000000000"

  object_lock_retention_days = 365
  deny_log_deletion          = true

  tamper_alarm_targets = {
    slack = "arn:aws:lambda:eu-west-1:123456789012:function:aws-events-to-slack"
  }
}

resource "aws_lambda_permission" "cloudtrail_tamper" {
  statement_id  = "AllowCloudTrailTamperEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = "aws-events-to-slack"
  principal     = "events.amazonaws.com"
  source_arn    = module.cloudtrail.tamper_alarm_rule_arn
}
```

- Object Lock applies to log files written after it is on. Older files can still be deleted, and
  versioning keeps a deleted one restorable for as many days as log files are kept. AWS cannot
  turn Object Lock off again on a bucket. Start with `GOVERNANCE`. Under `COMPLIANCE` a file
  cannot be removed before its retention ends unless the AWS account is closed.
- After an apply that turns Object Lock on, wait for the next log delivery and check that
  `aws cloudtrail get-trail-status --name <trail>` shows a new `LatestDeliveryTime` and no
  `LatestDeliveryError`. S3 requires a checksum header on uploads to a bucket with default
  retention, and no AWS page found says that CloudTrail sends one.
- `deny_log_deletion` turns versioning on, because a principal with `s3:PutObject` could otherwise
  empty a log file by writing over it. It does not stop the lifecycle rules. To delete the bucket
  or a log file on purpose, set it to `false` first and keep `versioning_enabled = true`. Otherwise
  the module suspends versioning and removes the lifecycle rules for old versions, which then stay
  in the bucket and are billed for good.
- The alarm sees API calls in the Region of the module, which is where a multi-Region trail is
  stopped or changed. The [aws-events-to-slack](../aws-events-to-slack) module already reports
  `StopLogging`, `DeleteTrail`, `UpdateTrail` and `PutBucketPolicy` when `cloudtrail_enabled` is
  on, so with both those four calls are reported twice. An apply that changes the trail or its bucket
  raises the alarm as well.
- The alarm does not cover the KMS key of the trail. When the key is disabled or scheduled for
  deletion, CloudTrail can no longer deliver and existing log files become unreadable, and nothing
  here reports it.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.0.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 4.57.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 4.57.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_cloudtrail.main](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudtrail) | resource |
| [aws_cloudwatch_event_rule.tamper](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_target.tamper](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_log_group.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_iam_role.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.cloudtrail_cloudwatch](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_s3_bucket.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_lifecycle_configuration.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_lifecycle_configuration) | resource |
| [aws_s3_bucket_object_lock_configuration.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_object_lock_configuration) | resource |
| [aws_s3_bucket_policy.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.cloudtrail](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_cloudwatch_role_name"></a> [cloudwatch\_role\_name](#input\_cloudwatch\_role\_name) | Name of the IAM role CloudTrail assumes to deliver events to CloudWatch Logs. IAM role names are unique per account, so set a distinct name for each instance of this module in one account. | `string` | `"cloudtrail-cloudwatch"` | no |
| <a name="input_deny_log_deletion"></a> [deny\_log\_deletion](#input\_deny\_log\_deletion) | Deny every principal in the bucket policy to delete log files or the bucket, or to bypass a governance lock. This also versions the bucket, so that an overwritten log file can be restored. Lifecycle rules still expire log files. A principal that may change the bucket policy can remove the statement. | `bool` | `false` | no |
| <a name="input_kms_key_arn"></a> [kms\_key\_arn](#input\_kms\_key\_arn) | KMS key ARN for encryption | `string` | n/a | yes |
| <a name="input_log_expiration_days"></a> [log\_expiration\_days](#input\_log\_expiration\_days) | Days after which the log files in S3 expire. Null keeps them forever. A longer object\_lock\_retention\_days takes precedence. On a versioned bucket S3 keeps an expired or deleted file for the same number of days again. | `number` | `90` | no |
| <a name="input_name_prefix"></a> [name\_prefix](#input\_name\_prefix) | Prefix for resource names | `string` | n/a | yes |
| <a name="input_object_lock_mode"></a> [object\_lock\_mode](#input\_object\_lock\_mode) | GOVERNANCE lets a principal with s3:BypassGovernanceRetention delete a locked log file. COMPLIANCE lets nobody delete it before the retention ends, the root user included. | `string` | `"GOVERNANCE"` | no |
| <a name="input_object_lock_retention_days"></a> [object\_lock\_retention\_days](#input\_object\_lock\_retention\_days) | Days for which S3 Object Lock keeps every new log file from being deleted or overwritten. Null leaves Object Lock off. AWS cannot turn Object Lock off again on a bucket or suspend its versioning, so before setting this back to null set versioning\_enabled to true, or the apply fails. Files already locked stay locked. | `number` | `null` | no |
| <a name="input_retention_in_days"></a> [retention\_in\_days](#input\_retention\_in\_days) | CloudWatch log retention in days | `number` | `365` | no |
| <a name="input_tamper_alarm_targets"></a> [tamper\_alarm\_targets](#input\_tamper\_alarm\_targets) | SNS topic or Lambda function ARNs that EventBridge notifies when a trail in this Region is stopped, changed or deleted, or when the policy, lock, versioning, lifecycle, encryption or public access block of the trail bucket changes. The key of each entry becomes the target ID. The topic policy or the function's permission must allow events.amazonaws.com to call it from tamper\_alarm\_rule\_arn. | `map(string)` | `{}` | no |
| <a name="input_versioning_enabled"></a> [versioning\_enabled](#input\_versioning\_enabled) | Version the trail bucket, so that a deleted or overwritten log file can be restored. Setting object\_lock\_retention\_days or deny\_log\_deletion turns this on as well. | `bool` | `false` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_cloudtrail_arn"></a> [cloudtrail\_arn](#output\_cloudtrail\_arn) | CloudTrail ARN |
| <a name="output_s3_bucket_arn"></a> [s3\_bucket\_arn](#output\_s3\_bucket\_arn) | CloudTrail S3 bucket ARN |
| <a name="output_tamper_alarm_rule_arn"></a> [tamper\_alarm\_rule\_arn](#output\_tamper\_alarm\_rule\_arn) | ARN of the EventBridge rule behind tamper\_alarm\_targets, or null when there are no targets |
<!-- END_TF_DOCS -->
