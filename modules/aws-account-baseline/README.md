# aws-account-baseline

Account-wide security settings for one AWS account. Every control has its own switch and is off by
default, because most of them can break something that relies on the old setting.

| Switch | What it can break | What turning it off does |
|---|---|---|
| `ebs_encryption_enabled` | Sharing new snapshots with another account, because the AWS managed key cannot be shared | New volumes are unencrypted again |
| `ebs_snapshot_public_access_blocked` | Snapshots shared with everyone. Public AMIs are not affected | Snapshots that were public become public again |
| `imdsv2_required` | New instances with software that speaks only IMDSv1 | New instances accept IMDSv1 again |
| `default_security_groups_closed` | Anything that uses the default group of the default VPC | The group stays without rules |
| `s3_public_access_blocked` | Buckets that serve objects publicly without CloudFront | Public policies and ACLs work again |
| `access_analyzer_enabled` | Nothing | The analyzer, its findings and its archive rules are deleted |
| `password_policy_enabled` | Nothing until a user changes the password. `max_age_days` also expires present ones | The account falls back to the AWS default policy |
| `guardduty_regions` | Nothing, but it costs money | The detector and all its findings are deleted |

These settings exist once per account, or once per account and Region. Call the module from one
root per account.

## Usage

```hcl
module "account_baseline" {
  source = "github.com/pipetail/terraform//modules/aws-account-baseline?ref=aws-account-baseline-v1.0.0"

  ebs_encryption_enabled             = true
  ebs_snapshot_public_access_blocked = true
  imdsv2_required                    = true
  default_security_groups_closed     = true
  s3_public_access_blocked           = true
  access_analyzer_enabled            = true
  password_policy_enabled            = true

  guardduty_regions  = ["eu-west-1", "us-east-1"]
  guardduty_features = ["S3_DATA_EVENTS"]
  guardduty_slack    = { lambda_function_arn = "arn:aws:lambda:eu-west-1:123456789012:function:aws-events-to-slack" }
}
```

## Regions

The module needs no provider aliases. It sets the `region` argument of AWS provider v6 on each
resource.

- The free regional controls cover every Region enabled in the account. Set `regions` to limit
  them, for example when a service control policy denies the others.
- GuardDuty runs only in `guardduty_regions`. Include `us-east-1`, where the events of global
  services such as IAM are recorded.

The default security group is closed only in the default VPC of each Region. Close the one of any
other VPC in the code that creates the VPC, because two owners of one group overwrite each other.
The terraform-aws-modules/vpc module does it by default.

## GuardDuty cost

A new detector turns on almost every paid feature by itself, for free during the first 30 days. The
module sets each feature explicitly, so a feature costs money only when `guardduty_features` names
it. Prices are for eu-west-1, first tier, from the
[AWS price list](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonGuardDuty/current/eu-west-1/index.json)
published on 16 December 2026.

| Feature | USD |
|---|---|
| Foundational, always on | 4.40 per million CloudTrail management events, 1.10 per GB of VPC flow and DNS logs |
| `S3_DATA_EVENTS` | 0.80 per million S3 data events |
| `EKS_AUDIT_LOGS` | 1.73 per million audit log events |
| `EBS_MALWARE_PROTECTION` | 0.03 per GB scanned, only after a finding on the instance |
| `RDS_LOGIN_EVENTS` | 1.09 per vCPU a month, 0.27 per Aurora Serverless ACU a month |
| `RDS_DATA_RISK` option | 3.27 per vCPU a month, 0.81 per ACU a month, on top of `RDS_LOGIN_EVENTS` |
| `LAMBDA_NETWORK_LOGS` | 1.10 per GB of network logs |
| `RUNTIME_MONITORING` | 1.50 per monitored vCPU a month |
| `AI_PROTECTION` | 1.10 per GB of AI data events |

GuardDuty reads flow, DNS and audit logs from its own copy, so none of them has to be turned on in
the account. `AI_ANALYST`, the investigation agent, is not managed.

Not every Region has every feature. If the apply fails because AWS refuses one, name it in
`guardduty_unsupported_features` for that Region.

To stop the cost without losing the findings, add the Region to `guardduty_suspended_regions`.
Removing it from `guardduty_regions` deletes them. Export them first if an incident may need them.

## Findings

GuardDuty findings of medium severity and higher go through an EventBridge rule to one SNS topic
per Region. The lower ones stay in the console, unless `guardduty_minimum_severity` is 1. `guardduty_slack`
subscribes the function of the [aws-events-to-slack](../aws-events-to-slack) module, which formats
them. One function serves all Regions. Other subscribers can use the `guardduty_topic_arns` output.

IAM Access Analyzer findings stay in the console, because aws-events-to-slack does not format them.

Security Hub is not part of this module. Its CSPM checks need AWS Config to record resources in
every Region. That costs 0.003 USD per recorded change plus 0.001 USD per check, so the bill grows
with the number of deployments, and the checks repeat what this module already sets.

## Adopting an account that has some of these controls

Put `import` blocks into the root's `migrations.tf`. Append `@<region>` to the ID of a regional
resource. Set the name variables to the present names first, because a new name replaces the
resource.

```hcl
module "account_baseline" {
  source = "github.com/pipetail/terraform//modules/aws-account-baseline?ref=aws-account-baseline-v1.0.0"

  s3_public_access_blocked = true
  access_analyzer_enabled  = true
  access_analyzer_name     = "present-analyzer"
  password_policy_enabled  = true
  guardduty_regions        = ["eu-west-1", "us-east-1"]
}

import {
  to = module.account_baseline.aws_s3_account_public_access_block.this[0]
  id = "123456789012"
}

import {
  to = module.account_baseline.aws_iam_account_password_policy.this[0]
  id = "iam-account-password-policy"
}

import {
  to = module.account_baseline.aws_accessanalyzer_analyzer.this["eu-west-1"]
  id = "present-analyzer@eu-west-1"
}

# aws guardduty list-detectors --region <region>
import {
  for_each = {
    eu-west-1 = "00000000000000000000000000000001"
    us-east-1 = "00000000000000000000000000000002"
  }

  to = module.account_baseline.aws_guardduty_detector.this[each.key]
  id = "${each.value}@${each.key}"
}
```

`for_each` in an `import` block needs Terraform 1.7.

| Control | Import |
|---|---|
| Access Analyzer, GuardDuty detector | Required where one exists. AWS allows one per Region, so the create fails. |
| Password policy, S3 block | Recommended. A create overwrites the present setting, and only an import shows the difference in the plan. |
| SNS topic, EventBridge rule and target, Lambda permission | Required where the names are the same as in the module. |
| EBS encryption, snapshot block, default security group | Not needed. The create sets the same value again or adopts the group. |
| IMDS defaults, GuardDuty features | Not possible. The create sets the value again. |

GuardDuty features that are on now are turned off by the first apply unless `guardduty_features`
names them. The plan shows them only as new resources, so list them before the adoption:

```sh
aws guardduty get-detector --region eu-west-1 --detector-id <id> --query Features
```

When the control is already in Terraform, a delete of the old resource resets the setting:

- In the same root, use `moved`, never a delete and a create.
- In another root, take it out of that state with `removed` first, then add it here.

```hcl
moved {
  from = aws_ebs_encryption_by_default.main["eu-west-1"]
  to   = module.account_baseline.aws_ebs_encryption_by_default.this["eu-west-1"]
}

# In the other root.
removed {
  from = aws_guardduty_detector.main

  lifecycle {
    destroy = false
  }
}
```

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.3.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.70.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.70.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_accessanalyzer_analyzer.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/accessanalyzer_analyzer) | resource |
| [aws_cloudwatch_event_rule.guardduty_findings](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_target.guardduty_findings](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_default_security_group.default_vpc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/default_security_group) | resource |
| [aws_ebs_encryption_by_default.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ebs_encryption_by_default) | resource |
| [aws_ebs_snapshot_block_public_access.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ebs_snapshot_block_public_access) | resource |
| [aws_ec2_instance_metadata_defaults.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ec2_instance_metadata_defaults) | resource |
| [aws_guardduty_detector.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/guardduty_detector) | resource |
| [aws_guardduty_detector_feature.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/guardduty_detector_feature) | resource |
| [aws_iam_account_password_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_account_password_policy) | resource |
| [aws_lambda_permission.guardduty_findings](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_s3_account_public_access_block.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_account_public_access_block) | resource |
| [aws_sns_topic.guardduty_findings](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic) | resource |
| [aws_sns_topic_policy.guardduty_findings](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_policy) | resource |
| [aws_sns_topic_subscription.guardduty_findings_to_slack](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic_subscription) | resource |
| [aws_regions.enabled](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/regions) | data source |
| [aws_regions.opt_in](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/regions) | data source |
| [aws_vpcs.default](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/vpcs) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_access_analyzer_enabled"></a> [access\_analyzer\_enabled](#input\_access\_analyzer\_enabled) | Create an IAM Access Analyzer for external access, with the account as its zone of trust. AWS allows one per account and Region. | `bool` | `false` | no |
| <a name="input_access_analyzer_name"></a> [access\_analyzer\_name](#input\_access\_analyzer\_name) | Name of the analyzer in each Region. Set it to the present name when adopting an analyzer, because a new name replaces it. | `string` | `"account"` | no |
| <a name="input_default_security_groups_closed"></a> [default\_security\_groups\_closed](#input\_default\_security\_groups\_closed) | Remove every rule from the default security group of the default VPC in each Region. Anything that still uses that group loses its traffic. Regions without a default VPC are skipped. | `bool` | `false` | no |
| <a name="input_ebs_encryption_enabled"></a> [ebs\_encryption\_enabled](#input\_ebs\_encryption\_enabled) | Encrypt new EBS volumes and snapshot copies by default, with the default EBS key of each Region. Existing volumes do not change. A snapshot encrypted with the AWS managed key cannot be shared with another account. | `bool` | `false` | no |
| <a name="input_ebs_snapshot_public_access_blocked"></a> [ebs\_snapshot\_public\_access\_blocked](#input\_ebs\_snapshot\_public\_access\_blocked) | Block public sharing of EBS snapshots. Snapshots that are public now stop being public until this is turned off again. Sharing with named accounts still works, and public AMIs are not affected. | `bool` | `false` | no |
| <a name="input_guardduty_feature_options"></a> [guardduty\_feature\_options](#input\_guardduty\_feature\_options) | Sub-settings to turn on for an enabled feature. EC2\_AGENT\_MANAGEMENT, ECS\_FARGATE\_AGENT\_MANAGEMENT and EKS\_ADDON\_MANAGEMENT let GuardDuty install the agent of RUNTIME\_MONITORING. RDS\_DATA\_RISK adds query analysis to RDS\_LOGIN\_EVENTS and costs about three times as much on top. Each one left out is turned off. | `set(string)` | `[]` | no |
| <a name="input_guardduty_features"></a> [guardduty\_features](#input\_guardduty\_features) | Paid GuardDuty features to turn on in every GuardDuty Region: S3\_DATA\_EVENTS, EKS\_AUDIT\_LOGS, EBS\_MALWARE\_PROTECTION, RDS\_LOGIN\_EVENTS, LAMBDA\_NETWORK\_LOGS, RUNTIME\_MONITORING, AI\_PROTECTION. Each feature left out is turned off. The foundational analysis of CloudTrail management events, VPC flow logs and DNS logs is always on. | `set(string)` | `[]` | no |
| <a name="input_guardduty_minimum_severity"></a> [guardduty\_minimum\_severity](#input\_guardduty\_minimum\_severity) | Lowest GuardDuty severity that is published to the SNS topics. 4 is medium, 7 is high. Lower findings stay in the GuardDuty console. 1 publishes all. | `number` | `4` | no |
| <a name="input_guardduty_regions"></a> [guardduty\_regions](#input\_guardduty\_regions) | Regions with a GuardDuty detector. Empty means no GuardDuty. Removing a Region deletes its detector and all its findings. Use guardduty\_suspended\_regions to stop the cost and keep them. | `set(string)` | `[]` | no |
| <a name="input_guardduty_rule_name"></a> [guardduty\_rule\_name](#input\_guardduty\_rule\_name) | Name of the EventBridge rule for findings in each GuardDuty Region | `string` | `"guardduty-findings"` | no |
| <a name="input_guardduty_slack"></a> [guardduty\_slack](#input\_guardduty\_slack) | Function that posts the findings to Slack: the lambda\_function\_arn output of the aws-events-to-slack module. It must be in this account and may be in another Region. | <pre>object({<br/>    lambda_function_arn = string<br/>  })</pre> | `null` | no |
| <a name="input_guardduty_suspended_regions"></a> [guardduty\_suspended\_regions](#input\_guardduty\_suspended\_regions) | Regions out of guardduty\_regions whose detector is suspended. It analyzes nothing, costs nothing and keeps its findings. | `set(string)` | `[]` | no |
| <a name="input_guardduty_topic_name"></a> [guardduty\_topic\_name](#input\_guardduty\_topic\_name) | Name of the SNS topic for findings in each GuardDuty Region. Set it to the present name when adopting a topic, because a new name replaces the topic and drops its subscribers. | `string` | `"guardduty-findings"` | no |
| <a name="input_guardduty_unsupported_features"></a> [guardduty\_unsupported\_features](#input\_guardduty\_unsupported\_features) | Features that AWS refuses in a Region, as a map of Region to feature names. The module does not set them there. Without the entry the apply fails on that feature. | `map(set(string))` | `{}` | no |
| <a name="input_imds_hop_limit"></a> [imds\_hop\_limit](#input\_imds\_hop\_limit) | Account default for the IMDS hop limit, used only with imdsv2\_required. It reaches every launch template that sets no hop limit of its own. A limit of 2 lets a container on a bridge network read the instance role. The default sets no preference. | `number` | `null` | no |
| <a name="input_imdsv2_required"></a> [imdsv2\_required](#input\_imdsv2\_required) | Require IMDSv2 on new instances that do not set http\_tokens themselves. Running instances do not change. Software that speaks only IMDSv1 loses its credentials on such an instance. | `bool` | `false` | no |
| <a name="input_password_policy"></a> [password\_policy](#input\_password\_policy) | Settings of the password policy. All four character classes are always required. max\_age\_days expires passwords, present ones included. Unset, a new policy has no expiry and an imported one keeps its own. | <pre>object({<br/>    minimum_length   = optional(number, 14)<br/>    reuse_prevention = optional(number, 24)<br/>    max_age_days     = optional(number)<br/>  })</pre> | `{}` | no |
| <a name="input_password_policy_enabled"></a> [password\_policy\_enabled](#input\_password\_policy\_enabled) | Manage the password policy for IAM users. It replaces the whole policy the account has now. A present password is checked against it only when the user changes it, except for max\_age\_days. | `bool` | `false` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Regions the regional controls apply to, except GuardDuty, which has guardduty\_regions. The default is every Region enabled in the account, so a Region opted in later is covered by the next apply. Pass a list when a service control policy denies some Regions. | `set(string)` | `null` | no |
| <a name="input_s3_public_access_blocked"></a> [s3\_public\_access\_blocked](#input\_s3\_public\_access\_blocked) | Turn on all four S3 Block Public Access settings for the whole account. Every bucket that serves objects through a public policy or ACL stops doing so. | `bool` | `false` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_access_analyzer_arns"></a> [access\_analyzer\_arns](#output\_access\_analyzer\_arns) | Analyzer ARN by Region |
| <a name="output_guardduty_detector_ids"></a> [guardduty\_detector\_ids](#output\_guardduty\_detector\_ids) | GuardDuty detector ID by Region |
| <a name="output_guardduty_topic_arns"></a> [guardduty\_topic\_arns](#output\_guardduty\_topic\_arns) | ARN of the SNS topic with GuardDuty findings by Region, for further subscribers |
| <a name="output_regions"></a> [regions](#output\_regions) | Regions the regional controls apply to, except GuardDuty |
<!-- END_TF_DOCS -->
