# pipetail-cloud-health-ingest

Forwards the AWS Health events of one Region to pipetail.cloud through an EventBridge rule, API
destination and connection, with an SQS dead-letter queue for events that could not be
delivered. The ingest key is not a Terraform input, so it never enters state: the connection is
created with a placeholder, and after apply you set the real key once with the snippet under
"Set the ingest key". Create one instance for each Region that holds resources, plus one in
us-east-1, where AWS delivers the Health events that are not tied to a Region.

## Usage

```hcl
module "pipetail_cloud_health_ingest" {
  source = "github.com/pipetail/terraform//modules/pipetail-cloud-health-ingest?ref=pipetail-cloud-health-ingest-v2.2.1"
}
```

## Send more than AWS Health

Select the sets for each Region. Each set adds one rule on the existing destination, role and
optional dead-letter queue. CloudTrail events need a logging trail that records those events.
Undelivered events include their request parameters in the queue.

```hcl
provider "aws" {
  alias  = "virginia"
  region = "us-east-1"
}

module "pipetail_cloud_health_ingest" {
  source     = "github.com/pipetail/terraform//modules/pipetail-cloud-health-ingest?ref=pipetail-cloud-health-ingest-v2.2.1"
  event_sets = ["alarms", "console-login", "root-calls", "api-calls", "data-protection"]
}

module "pipetail_cloud_health_ingest_virginia" {
  source     = "github.com/pipetail/terraform//modules/pipetail-cloud-health-ingest?ref=pipetail-cloud-health-ingest-v2.2.1"
  providers  = { aws = aws.virginia }
  event_sets = ["alarms", "console-login", "root-calls", "iam-calls", "root-read-only-calls"]
}
```

| Set | Events | Region |
| --- | --- | --- |
| `alarms` | CloudWatch transitions to ALARM or OK except alarms starting with `TargetTracking-` | Wherever alarms run |
| `console-login` | Root, failed and missing or non-Yes MFA console sign-ins | Each sign-in Region |
| `root-calls` | Root API writes | Each API Region |
| `root-read-only-calls` | Root reads with `ENABLED_WITH_ALL_CLOUDTRAIL_MANAGEMENT_EVENTS` | Each API Region |
| `api-calls` | Trail changes, bucket policy writes, security group ingress, instance stops and terminations except Auto Scaling | Each API Region |
| `data-protection` | Key, backup, storage, database and cluster changes, SSM sessions and refused RDS deletions | Each API Region |
| `iam-calls` | IAM identity, access and trust changes except Auto Scaling | [us-east-1 only](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-troubleshooting.html) |

[EventBridge](https://aws.amazon.com/eventbridge/pricing/) ingests AWS management events for
free and charges for each API destination invocation. In accounts that use root frequently,
`root-read-only-calls` can forward a [high volume of read-only events](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-service-event-cloudtrail-management.html).

[CloudTrail](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-event-reference-aws-console-sign-in-events.html)
can record root sign-ins in us-east-1, us-east-2 or us-west-2. For full root coverage enable
`console-login` in all three. IAM users can also land in eu-north-1 or ap-southeast-2 via the
global endpoint, or in the Region of a Regional endpoint.

Use `additional_event_patterns` for custom JSON patterns. A key cannot also be selected in
`event_sets`. Avoid overlapping matches. For example, pipetail.cloud already reports successful
RDS deletions from RDS events.

## Upgrade from 2.1.0

1. Use AWS provider 5.39.0 or later for the EventBridge rule state. Upgrading to 2.2.1
   updates each target's retry policy in place to allow up to 185 retries within one hour.
2. Move matching keys from `additional_event_patterns` into `event_sets` in the same change.
   Keep the module address, `name` and `target_id`. Each rule and target keeps its
   `additional["key"]` address. Check the plan for zero replacements and deletions.
3. Moving resources from the root module into this module requires Terraform 1.3 or later.
   To adopt a standalone `pipetail-cloud-root-read-only-calls` rule with an automatically
   assigned target ID, select `root-read-only-calls` in its Region. Remove the standalone
   rule and target declarations and append these blocks to the caller's `migrations.tf`.
   Adjust the module label to match the caller.

```hcl
moved {
  from = aws_cloudwatch_event_rule.root_read_only_calls
  to   = module.pipetail_cloud_health_ingest_virginia.aws_cloudwatch_event_rule.additional["root-read-only-calls"]
}

moved {
  from = aws_cloudwatch_event_target.root_read_only_calls
  to   = module.pipetail_cloud_health_ingest_virginia.aws_cloudwatch_event_target.additional["root-read-only-calls"]
}
```

4. Keep the old role and policy during the move. Point the old role's trust condition at
   the same rule ARN using its literal ARN or a data lookup. Check that the plan moves the
   rule and updates the same target in place. Stop on any replacement. After the workflow
   finishes, verify delivery through the shared role and check the queue. Keep the old role
   through the retry window for pending deliveries before removing it and its policy separately.

## Set the ingest key

Generate the key in pipetail.cloud under Settings. Then run this snippet once for each instance of
the module, with `region` set to that instance's Region and `name` set to its `name` input. It
needs bash or zsh.

```bash
(
  set -e
  region="eu-central-1"
  name="pipetail-cloud-health-ingest"
  d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
  printf 'Paste the AWS Health ingest key (input hidden): ' >&2
  IFS= read -rs key; printf '\n' >&2
  printf '{"Name":"%s","AuthorizationType":"API_KEY","AuthParameters":{"ApiKeyAuthParameters":{"ApiKeyName":"X-Pipetail-Ingest-Key","ApiKeyValue":"%s"}}}' "$name" "$key" > "$d/connection.json"
  aws events update-connection --region "$region" --cli-input-json "file://$d/connection.json"
)
```

The snippet writes the key straight to EventBridge, so the key never enters Terraform state. It
also keeps the key out of the process arguments and the shell history. `printf` is a shell builtin
that writes the key into a temporary file, and the `trap` removes that file even if you interrupt
the snippet. To rotate the key, run the snippet again with the new value. No apply is needed.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.2.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 5.39.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 5.39.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_cloudwatch_event_api_destination.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_api_destination) | resource |
| [aws_cloudwatch_event_connection.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_connection) | resource |
| [aws_cloudwatch_event_rule.additional](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_target.additional](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_iam_role.invoke](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.invoke](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_sqs_queue.dlq](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sqs_queue) | resource |
| [aws_sqs_queue_policy.dlq](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sqs_queue_policy) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_additional_event_patterns"></a> [additional\_event\_patterns](#input\_additional\_event\_patterns) | More events to send to pipetail.cloud, as a map from a short name to an EventBridge event pattern in JSON. Each entry becomes its own rule, named after `name` and the key. pipetail.cloud accepts CloudTrail API calls, console sign-ins and CloudWatch alarm state changes. Everything these patterns match is posted, so match only what you want to read. | `map(string)` | `{}` | no |
| <a name="input_api_endpoint"></a> [api\_endpoint](#input\_api\_endpoint) | pipetail.cloud endpoint the events are posted to. The default is the portal's ingest URL; override it only if pipetail.cloud gives you a different one. | `string` | `"https://api.pipetail.cloud/ingest/aws-health"` | no |
| <a name="input_create_dlq"></a> [create\_dlq](#input\_create\_dlq) | Create an SQS dead-letter queue holding events EventBridge could not deliver. With this off, an event EventBridge gives up on is dropped and no copy of it exists anywhere. | `bool` | `true` | no |
| <a name="input_event_sets"></a> [event\_sets](#input\_event\_sets) | EventBridge sets to forward alongside AWS Health. Select iam-calls only in us-east-1. | `set(string)` | `[]` | no |
| <a name="input_invocation_rate_limit_per_second"></a> [invocation\_rate\_limit\_per\_second](#input\_invocation\_rate\_limit\_per\_second) | Ceiling on how many events per second EventBridge sends to the endpoint. All rules of this instance, also those from `additional_event_patterns`, share it. Events above the ceiling back up behind it and expire once they pass the target's maximum event age. | `number` | `10` | no |
| <a name="input_name"></a> [name](#input\_name) | Base name for the EventBridge connection, API destination, rule and dead-letter queue (suffixed -dlq). All four are Regional, so the same name is safe in every Region; the IAM role is global and is created from this as a prefix with a unique suffix appended by AWS, so instantiating the module in several Regions never collides on it. | `string` | `"pipetail-cloud-health-ingest"` | no |
| <a name="input_target_id"></a> [target\_id](#input\_target\_id) | Target id on the EventBridge rule. Changing a target's id forces EventBridge to replace it, so set this to the existing id when adopting a target that was created outside the module; leave the default everywhere else. | `string` | `"pipetail-cloud-ingest"` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_api_destination_arn"></a> [api\_destination\_arn](#output\_api\_destination\_arn) | ARN of the API destination the rule delivers to |
| <a name="output_dlq_arn"></a> [dlq\_arn](#output\_dlq\_arn) | ARN of the dead-letter queue, or null when create\_dlq is false |
| <a name="output_dlq_queue_url"></a> [dlq\_queue\_url](#output\_dlq\_queue\_url) | URL of the dead-letter queue to read undelivered events from, or null when create\_dlq is false |
| <a name="output_rule_arn"></a> [rule\_arn](#output\_rule\_arn) | ARN of the EventBridge rule matching AWS Health events in this Region |
<!-- END_TF_DOCS -->
