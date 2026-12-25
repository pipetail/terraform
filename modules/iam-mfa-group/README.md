# iam-mfa-group

An IAM group that refuses its members everything until they sign in with MFA, except setting up MFA
and changing the password of their own user. An explicit deny beats every allow, so the rule also
holds for a member with `AdministratorAccess`.

```hcl
module "iam_mfa_group" {
  source = "github.com/pipetail/terraform//modules/iam-mfa-group?ref=iam-mfa-group-v1.0.0"

  user_names = ["alice", "bob"]
}
```

The users are created elsewhere. People who come through IAM Identity Center or SAML are not IAM
users, so set their MFA rule in the identity provider.

## What the rule covers

By default it covers console sessions. A request signed with a plain access key passes, so scripts
keep working. `covers_access_keys = true` refuses those too:

- every script with a plain access key of a member stops. Count such calls in CloudTrail first.
- `sts:AssumeRole` with a key stays possible only for `mfa_protected_role_arns`, whose trust
  policies check the MFA code.
- other calls need a session from `aws sts get-session-token` with an MFA code.

In both forms:

- a member sets up the first device in the console. A plain access key cannot add one, because a
  leaked key would otherwise pass every MFA check with its own device.
- without MFA the setup works on the member's own user only. An administrator who signed in with
  just a password can neither read nor set up the MFA of somebody else.
- removing a device needs MFA. An administrator resets a lost one.

## Membership

`user_names` is the whole membership by default, and an apply removes a user who was added by hand.
With `exclusive_membership = false` the module only adds the named users and leaves others alone.
Changing this value replaces the membership resources, which can drop members for the length of the
apply. Run a second plan after it, and apply again if it still wants to add somebody.

## Before the first apply

A mistake here locks people out. Keep one way in that the group does not cover until every member
has signed in, for example the root user with MFA.

1. Check who has a device: `aws iam list-mfa-devices --user-name <name>`. A member without one
   reaches only the MFA setup under **Security credentials** at the next sign-in.
2. Start with one user in `user_names`. Sign in without MFA and check that only the setup works,
   then sign in with MFA. Run that user's scripts, also a `docker push` to ECR.
3. Add the others.

To go back, take the user out of `user_names` and apply. If nobody can apply, the root user removes
the user from the group in the console.

## Move from a group of your own

Run both groups side by side, so the members are never without a deny. Denies add up, and the
stricter rule wins while both exist.

1. Add the module with a `group_name` that the account does not have yet and the members of the old
   group. Keep the old group unchanged. Set `covers_access_keys = true` if the old rule also
   refuses access keys, or that part ends with step 4. A user can be in ten groups by default.
2. Apply, and compare the members of both groups with `aws iam get-group --group-name <name>`.
3. Take one user out of the old group and sign in without MFA. Only the setup may work. Then put
   the user back.
4. Remove the old group, its policy and its membership in a second pull request. Keep every other
   grant that the old group carries, or move it to another group first.

Do not import the old group into the module and do not use `moved` for it. The apply would replace
its policy, and the members would have no deny in between.

If the old rule lets only an administrator add the first device, step 4 opens that to each member in
the console.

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
| [aws_iam_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_group) | resource |
| [aws_iam_group_membership.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_group_membership) | resource |
| [aws_iam_group_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_group_policy) | resource |
| [aws_iam_user_group_membership.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_user_group_membership) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_covers_access_keys"></a> [covers\_access\_keys](#input\_covers\_access\_keys) | Also refuse requests signed with an access key and no MFA. False limits the rule to console sessions and leaves scripts with a plain access key alone. | `bool` | `false` | no |
| <a name="input_exclusive_membership"></a> [exclusive\_membership](#input\_exclusive\_membership) | Make user\_names the whole membership, so an apply removes a user added by hand. False only adds the named users and leaves others in the group. | `bool` | `true` | no |
| <a name="input_group_name"></a> [group\_name](#input\_group\_name) | Name of the group. Pick one that the account does not have yet, also when the module replaces a group of your own. | `string` | `"mfa-required"` | no |
| <a name="input_mfa_protected_role_arns"></a> [mfa\_protected\_role\_arns](#input\_mfa\_protected\_role\_arns) | Roles that members may assume with an access key and an MFA code. The trust policy of each must require aws:MultiFactorAuthPresent. Only used when covers\_access\_keys is true. | `list(string)` | `[]` | no |
| <a name="input_user_names"></a> [user\_names](#input\_user\_names) | Names of the IAM users in the group. A user who is not in the group is not covered. Never add an automation user when covers\_access\_keys is true. | `list(string)` | `[]` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_group_arn"></a> [group\_arn](#output\_group\_arn) | ARN of the group that requires MFA |
| <a name="output_group_name"></a> [group\_name](#output\_group\_name) | Name of the group that requires MFA |
<!-- END_TF_DOCS -->
