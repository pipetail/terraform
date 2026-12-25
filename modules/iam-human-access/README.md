# iam-human-access

IAM roles and rules for people who sign in to an AWS account with an IAM user:

- an **admin** role, a **power-user** role below it, and a **break-glass** role with an alarm on use.
  The trust policy of each names its users and requires MFA.
- a **group** that refuses its members everything without MFA, except setting it up.

Each part exists only when its list of users is not empty. The users themselves are created
elsewhere. People who come through IAM Identity Center or SAML do not need this module, and their
sessions carry no `aws:MultiFactorAuthPresent`, so they cannot assume these roles.

```hcl
module "iam_human_access" {
  source = "github.com/pipetail/terraform//modules/iam-human-access?ref=iam-human-access-v1.0.0"

  admin_user_arns       = ["arn:aws:iam::123456789012:user/alice"]
  power_user_arns       = ["arn:aws:iam::123456789012:user/bob"]
  break_glass_user_arns = ["arn:aws:iam::123456789012:user/alice", "arn:aws:iam::123456789012:user/carol"]
  mfa_user_names        = ["alice", "bob", "carol"]

  terraform_state_bucket_arns = ["arn:aws:s3:::example-terraform-state"]

  cloudtrail_log_group_name = "example-cloudtrail-logs"
  alarm_topic_arns          = ["arn:aws:sns:eu-west-1:123456789012:example-alarms"]
}
```

## Before the first apply

A mistake here locks people out. Keep one way in that this module does not touch until every person
has signed in through it, for example the present admin access of one user or the root user with MFA.

1. Every named user registers an MFA device. `aws iam list-mfa-devices --user-name <name>` must
   print one. For a member of the group without a device only the MFA setup page works.
2. Each role gets at least two users, so that a lost phone does not close it.
3. Everybody who uses the AWS CLI adds the MFA device to the profile of the role, and starts a new
   session:

   ```ini
   [profile example-admin]
   role_arn       = arn:aws:iam::123456789012:role/admin
   source_profile = example
   mfa_serial     = arn:aws:iam::123456789012:mfa/alice
   ```

4. Apply the roles first. Add `mfa_user_names` after each person has assumed a role once, starting
   with a single user.

To go back, empty the list of the part that fails. If nobody can apply any more, the root user or
the kept admin removes the user from the group, or edits the trust policy of the role.

## MFA for the group

By default the rule covers console sessions. A request signed with an access key passes, so scripts
keep working. `mfa_covers_access_keys = true` refuses those too:

- every script with a plain access key of a member stops. Count such calls in CloudTrail before
  turning it on.
- `sts:AssumeRole` with a key stays possible only for the roles of this module and
  `mfa_protected_role_arns`, whose trust policies check the MFA code.
- other calls need a session from `aws sts get-session-token` with an MFA code.

In both forms a member sets up the first device in the console. An access key alone cannot add one,
because a leaked key would otherwise pass every MFA check with its own device.

The membership is exactly `mfa_user_names`. A new user is not covered until the list names them.

## Power user

The role gets `PowerUserAccess` and `IAMReadOnlyAccess`. The module denies what would lead from
there to admin rights: secret values, the Terraform state, access grants to EKS clusters, and every
role that `power_user_assumable_role_arns` does not name.

It is a guard against mistakes and a stolen session, not a hard wall. A power user can still change
the code of a Lambda function, or open a shell on an instance, that runs with a stronger role.

## Break-glass

The role has full access for at most one hour. Any call to assume it and any call made with it
raises the alarm `<role name>-used`. CloudTrail delivers to CloudWatch Logs with a delay of some
minutes. The alarm stays on during use, so a second use soon after the first sends no new message.

The trail has to be a multi-region one, since STS records a call in the region that served it. Test
the role after the first apply and once in a while: assume it, make one call, and wait for the
message. `cloudwatch_alarms_sns_topic_arn` of the module `aws-events-to-slack`, or any topic that
CloudWatch can publish to, brings the alarm to people.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.3.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 5.0.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 5.0.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_cloudwatch_log_metric_filter.break_glass](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_metric_filter) | resource |
| [aws_cloudwatch_metric_alarm.break_glass](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_iam_group.mfa_required](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_group) | resource |
| [aws_iam_group_membership.mfa_required](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_group_membership) | resource |
| [aws_iam_group_policy.mfa_required](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_group_policy) | resource |
| [aws_iam_role.admin](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.break_glass](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.power_user](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.power_user](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.admin](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.break_glass](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.power_user](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_admin_role_name"></a> [admin\_role\_name](#input\_admin\_role\_name) | Name of the admin role | `string` | `"admin"` | no |
| <a name="input_admin_user_arns"></a> [admin\_user\_arns](#input\_admin\_user\_arns) | ARNs of the IAM users who may assume the admin role with MFA. An empty list creates no role. | `list(string)` | `[]` | no |
| <a name="input_alarm_topic_arns"></a> [alarm\_topic\_arns](#input\_alarm\_topic\_arns) | SNS topics that get the break-glass alarm. CloudWatch must be allowed to publish to them. | `list(string)` | `[]` | no |
| <a name="input_break_glass_role_name"></a> [break\_glass\_role\_name](#input\_break\_glass\_role\_name) | Name of the break-glass role | `string` | `"break-glass"` | no |
| <a name="input_break_glass_user_arns"></a> [break\_glass\_user\_arns](#input\_break\_glass\_user\_arns) | ARNs of the IAM users who may assume the break-glass role with MFA. An empty list creates no role. Needs cloudtrail\_log\_group\_name and alarm\_topic\_arns. | `list(string)` | `[]` | no |
| <a name="input_cloudtrail_log_group_name"></a> [cloudtrail\_log\_group\_name](#input\_cloudtrail\_log\_group\_name) | CloudWatch log group of a multi-region CloudTrail trail with management events, in the region of the module. The break-glass alarm reads it. | `string` | `null` | no |
| <a name="input_max_session_duration"></a> [max\_session\_duration](#input\_max\_session\_duration) | Longest session of the admin and power-user roles in seconds. A break-glass session lasts at most one hour. | `number` | `3600` | no |
| <a name="input_mfa_covers_access_keys"></a> [mfa\_covers\_access\_keys](#input\_mfa\_covers\_access\_keys) | Also refuse requests signed with an access key and no MFA. False limits the rule to console sessions and leaves scripts with a plain access key alone. | `bool` | `false` | no |
| <a name="input_mfa_group_name"></a> [mfa\_group\_name](#input\_mfa\_group\_name) | Name of the group that requires MFA | `string` | `"mfa-required"` | no |
| <a name="input_mfa_protected_role_arns"></a> [mfa\_protected\_role\_arns](#input\_mfa\_protected\_role\_arns) | Further roles, such as those in other accounts, that group members may assume with an access key and an MFA code. The trust policy of each must require aws:MultiFactorAuthPresent. The roles of this module are always included. Only used when mfa\_covers\_access\_keys is true. | `list(string)` | `[]` | no |
| <a name="input_mfa_user_names"></a> [mfa\_user\_names](#input\_mfa\_user\_names) | Names of the IAM users in the group that requires MFA. The list is the whole membership, so an apply removes a user added by hand. An empty list creates no group. Never add an automation user when mfa\_covers\_access\_keys is true. | `list(string)` | `[]` | no |
| <a name="input_power_user_arns"></a> [power\_user\_arns](#input\_power\_user\_arns) | ARNs of the IAM users who may assume the power-user role with MFA. An empty list creates no role. | `list(string)` | `[]` | no |
| <a name="input_power_user_assumable_role_arns"></a> [power\_user\_assumable\_role\_arns](#input\_power\_user\_assumable\_role\_arns) | Roles the power-user role may assume. Every other role is denied, because one that trusts the whole account could lead to admin rights. | `list(string)` | `[]` | no |
| <a name="input_power_user_policy_arns"></a> [power\_user\_policy\_arns](#input\_power\_user\_policy\_arns) | Managed policies of the power-user role. The denies of the module apply on top. | `list(string)` | <pre>[<br/>  "arn:aws:iam::aws:policy/PowerUserAccess",<br/>  "arn:aws:iam::aws:policy/IAMReadOnlyAccess"<br/>]</pre> | no |
| <a name="input_power_user_reads_secrets"></a> [power\_user\_reads\_secrets](#input\_power\_user\_reads\_secrets) | Let the power-user role read the values of Secrets Manager secrets | `bool` | `false` | no |
| <a name="input_power_user_role_name"></a> [power\_user\_role\_name](#input\_power\_user\_role\_name) | Name of the power-user role | `string` | `"power-user"` | no |
| <a name="input_terraform_state_bucket_arns"></a> [terraform\_state\_bucket\_arns](#input\_terraform\_state\_bucket\_arns) | ARNs of the S3 buckets with Terraform state. The power-user role is denied access to them, because state holds secrets in plain text and a changed state steers the next apply. | `list(string)` | `[]` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_admin_role_arn"></a> [admin\_role\_arn](#output\_admin\_role\_arn) | ARN of the admin role, null without admin\_user\_arns |
| <a name="output_break_glass_role_arn"></a> [break\_glass\_role\_arn](#output\_break\_glass\_role\_arn) | ARN of the break-glass role, null without break\_glass\_user\_arns |
| <a name="output_mfa_group_name"></a> [mfa\_group\_name](#output\_mfa\_group\_name) | Name of the group that requires MFA, null without mfa\_user\_names |
| <a name="output_power_user_role_arn"></a> [power\_user\_role\_arn](#output\_power\_user\_role\_arn) | ARN of the power-user role, null without power\_user\_arns |
<!-- END_TF_DOCS -->
