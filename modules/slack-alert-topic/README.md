# slack-alert-topic

Creates an SNS topic for CloudWatch alarms and RDS events and connects it to the function of the
[`aws-events-to-slack`](../aws-events-to-slack) module. Alarms and RDS events can publish only to a
topic in their own Region, so call the module once per Region. All topics share one function.

## Usage

```hcl
module "alert_topic" {
  source   = "github.com/pipetail/terraform//modules/slack-alert-topic?ref=slack-alert-topic-v1.0.0"
  for_each = toset(["eu-west-1", "us-east-1"])

  region = each.key
  # lambda_function_arn output of the aws-events-to-slack module
  lambda_function_arn = "arn:aws:lambda:eu-west-1:123456789012:function:aws-events-to-slack"

  rds_event_subscriptions = {
    instances = { source_type = "db-instance", event_categories = ["failover", "maintenance"] }
  }
}
```

Set `alarm_actions` and `ok_actions` of an alarm to `module.alert_topic["<region>"].sns_topic_arn`
of the alarm's own Region.

When the topic or the function is in an opt-in Region, set `sns_service_principal` by the
[SNS table for Lambda](https://docs.aws.amazon.com/sns/latest/dg/sns-cross-region-delivery.html).

## Moving existing resources into the module

Pass the present names in `name`, `lambda_statement_id` and `rds_event_subscriptions[*].name`. A
change of any of them replaces the resource, and a replaced topic loses the subscribers that
Terraform does not manage. Then move the four resources:

```hcl
moved {
  from = aws_sns_topic.alarms
  to   = module.alert_topic["eu-west-1"].aws_sns_topic.this
}

moved {
  from = aws_sns_topic_subscription.alarms_to_lambda
  to   = module.alert_topic["eu-west-1"].aws_sns_topic_subscription.lambda
}

moved {
  from = aws_lambda_permission.alarms_sns
  to   = module.alert_topic["eu-west-1"].aws_lambda_permission.this
}

moved {
  from = aws_db_event_subscription.instances
  to   = module.alert_topic["eu-west-1"].aws_db_event_subscription.this["instances"]
}
```

The plan then adds only the topic policy, which replaces the default policy AWS gave the topic. If
something else publishes to the topic, add its service to `publisher_services` first. Read the
present policy before the move. The module replaces it, so a grant to another account would be lost,
and such a topic should stay outside the module.

Resources that use a provider alias for their Region need one apply with AWS provider 6 before the
move, so that the state holds their Region.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.3.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.0.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.0.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_db_event_subscription.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/db_event_subscription) | resource |
| [aws_lambda_permission.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_sns_topic.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic) | resource |
| [aws_sns_topic_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_policy) | resource |
| [aws_sns_topic_subscription.lambda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_subscription) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_kms_key_arn"></a> [kms\_key\_arn](#input\_kms\_key\_arn) | Customer managed KMS key for the topic. Its policy must let every service in publisher\_services use kms:GenerateDataKey* and kms:Decrypt, or their messages are lost. | `string` | `null` | no |
| <a name="input_lambda_function_arn"></a> [lambda\_function\_arn](#input\_lambda\_function\_arn) | ARN of the function that posts to Slack, the lambda\_function\_arn output of the aws-events-to-slack module. It may live in another Region. | `string` | n/a | yes |
| <a name="input_lambda_statement_id"></a> [lambda\_statement\_id](#input\_lambda\_statement\_id) | Statement ID of the Lambda permission. Set it to the present ID when an existing permission moves into the module, because a change replaces the permission. | `string` | `null` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the SNS topic | `string` | `"cloudwatch-alarms"` | no |
| <a name="input_publisher_services"></a> [publisher\_services](#input\_publisher\_services) | AWS services of this account that may publish to the topic | `list(string)` | <pre>[<br/>  "cloudwatch.amazonaws.com",<br/>  "events.rds.amazonaws.com"<br/>]</pre> | no |
| <a name="input_rds_event_ids"></a> [rds\_event\_ids](#input\_rds\_event\_ids) | RDS event IDs to forward, such as RDS-EVENT-0049. Unset, every subscribed event goes to Slack. Set, the subscription passes these events and CloudWatch alarms, and drops everything else on the topic. | `list(string)` | `[]` | no |
| <a name="input_rds_event_subscriptions"></a> [rds\_event\_subscriptions](#input\_rds\_event\_subscriptions) | RDS event subscriptions that publish to the topic. source\_type is a value such as db-instance or db-cluster. Without source\_ids every source of that type counts, and without event\_categories every category. | <pre>map(object({<br/>    name             = optional(string)<br/>    source_type      = string<br/>    source_ids       = optional(list(string))<br/>    event_categories = optional(list(string))<br/>  }))</pre> | `{}` | no |
| <a name="input_region"></a> [region](#input\_region) | Region of the topic. CloudWatch alarms and RDS events can publish only to a topic in their own Region. Unset, the provider's Region applies. | `string` | `null` | no |
| <a name="input_sns_service_principal"></a> [sns\_service\_principal](#input\_sns\_service\_principal) | Service principal in the Lambda permission. Set `alarm_actions` and `ok_actions` of an alarm to `module.alert_topic["<region>"].sns_topic_arn`
of the alarm's own Region.

When the topic or the function is in an opt-in Region, SNS delivers only through a Regional principal such as sns.me-central-1.amazonaws.com. | `string` | `"sns.amazonaws.com"` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_sns_topic_arn"></a> [sns\_topic\_arn](#output\_sns\_topic\_arn) | ARN of the topic, for alarm\_actions and ok\_actions |
<!-- END_TF_DOCS -->
