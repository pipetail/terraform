# github-oidc

Creates the GitHub Actions OIDC identity provider in an AWS account and an IAM role that
workflows from one repository can assume with `aws-actions/configure-aws-credentials`, so CI
needs no long-lived access keys. By default only runs on the default branch (`default_branch`,
`master` unless set) can assume the role; pull requests, environments and other branches have to
be listed in `allowed_subjects`, which are matched exactly. Grant permissions with
`managed_policy_arns`, or attach your own policy to the role named in the `role_name` output.

An account holds only one provider per URL. The module creates it unless `create_oidc_provider`
is `false`, in which case it looks up the existing one, so a second instance in the same account
(another repository) sets `create_oidc_provider = false`.

## Plan role

`enable_plan_role = true` adds a second, read-only role for `terraform plan`, trusted by pull
requests and the default branch (`plan_allowed_subjects` overrides that list). It gets
`ReadOnlyAccess` and, from the inputs, read access to the state bucket with write access to
`*.tflock` lock files only, lock items (never the `-md5` state digests) in the DynamoDB lock
table, `secretsmanager:GetSecretValue` on the named secrets and `kms:Decrypt` with
`kms:GenerateDataKey` on the named keys. Plan workflows assume `plan_role_arn`, so the admin role
(`role_arn`) needs no `allowed_subjects` and stays on the default branch.

## Restrict role access by workflow

Each role can require a matching `job_workflow_ref` in addition to its exact audience and
subject checks. Both inputs default to `null`, which leaves the corresponding role's trust
policy unchanged. A token without the claim cannot assume a role that requires it.

The apply role matches the entire workflow path and ref with `StringEquals`. The plan role
uses `StringLike` so a single workflow file can handle different pull request numbers.
A plan pattern that matches every workflow in the repository makes the workflow check a no-op.
For a reusable workflow, use the called workflow's path and ref.

```hcl
default_branch    = "main"
job_workflow_refs = ["example-org/example-repo/.github/workflows/apply.yml@refs/heads/main"]

enable_plan_role = true
plan_job_workflow_refs = [
  "example-org/example-repo/.github/workflows/plan.yml@refs/heads/main",
  "example-org/example-repo/.github/workflows/plan.yml@refs/pull/*/merge",
]
```

GitHub documents `job_workflow_ref` for reusable workflows. For a job that a workflow runs
directly, use `workflow_names` and `plan_workflow_names`, which match the `workflow` claim (the
`name` of the workflow) with `StringEquals`. Both also default to `null`. A role with refs and
names requires both to match.

A name is not unique. Anyone who can add a workflow to an allowed branch can reuse it, and a pull
request can reuse the name that the plan role trusts. The check limits which workflows get the
role by accident, and `allowed_subjects` stays the security boundary.

```hcl
workflow_names = ["terraform apply"]

enable_plan_role    = true
plan_workflow_names = ["terraform plan"]
```

## Usage

```hcl
module "github_oidc" {
  source = "github.com/pipetail/terraform//modules/github-oidc?ref=github-oidc-v1.2.0"

  repository_name = "example-org/example-repo"
}
```

With a plan role for pull requests and the admin role on `main` only:

```hcl
module "github_oidc" {
  source = "github.com/pipetail/terraform//modules/github-oidc?ref=github-oidc-v1.2.0"

  repository_name = "example-org/example-repo"
  default_branch  = "main"

  managed_policy_arns = ["arn:aws:iam::aws:policy/AdministratorAccess"]

  enable_plan_role            = true
  terraform_state_bucket_arns = ["arn:aws:s3:::example-terraform-state"]
  plan_secret_arns            = ["arn:aws:secretsmanager:eu-west-1:123456789012:secret:example-AbCdEf"]
}
```

## Example

[examples/03-aws-github-actions-oidc](../../examples/03-aws-github-actions-oidc) creates the role
for pushes to `master` and pull requests, attaches a custom policy for pushing to ECR, and adds the
read-only plan role.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.1.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 4.2.0, < 7.0.0 |
| <a name="requirement_tls"></a> [tls](#requirement\_tls) | >= 4.0.0, < 5.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 4.2.0, < 7.0.0 |
| <a name="provider_tls"></a> [tls](#provider\_tls) | >= 4.0.0, < 5.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_iam_openid_connect_provider.github](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_openid_connect_provider) | resource |
| [aws_iam_role.github_actions](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.plan](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.plan](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.github_actions](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.plan_read_only](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_openid_connect_provider.github](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_openid_connect_provider) | data source |
| [tls_certificate.token](https://registry.terraform.io/providers/hashicorp/tls/latest/docs/data-sources/certificate) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_allowed_subjects"></a> [allowed\_subjects](#input\_allowed\_subjects) | Exact OIDC `sub` claims allowed to assume the role, e.g. `repo:org/repo:ref:refs/heads/master`, `repo:org/repo:pull_request`, `repo:org/repo:environment:prod`. Matched with StringEquals, so wildcards are not honoured. Defaults to the repository's master branch only. | `list(string)` | `null` | no |
| <a name="input_create_oidc_provider"></a> [create\_oidc\_provider](#input\_create\_oidc\_provider) | Create the GitHub OIDC identity provider. Set to false when the account already has one (an account holds one provider per URL), so this module looks it up instead. | `bool` | `true` | no |
| <a name="input_default_branch"></a> [default\_branch](#input\_default\_branch) | The repository's default branch. The admin role trusts only this branch unless `allowed_subjects` is set, and the plan role trusts it besides pull requests. | `string` | `"master"` | no |
| <a name="input_enable_plan_role"></a> [enable\_plan\_role](#input\_enable\_plan\_role) | Create a read-only role for `terraform plan`, trusted by pull requests and the default branch, so the admin role can stay limited to the default branch. | `bool` | `false` | no |
| <a name="input_job_workflow_refs"></a> [job\_workflow\_refs](#input\_job\_workflow\_refs) | Exact OIDC `job_workflow_ref` values for the apply role (StringEquals). Null omits the workflow check. | `list(string)` | `null` | no |
| <a name="input_managed_policy_arns"></a> [managed\_policy\_arns](#input\_managed\_policy\_arns) | IAM Managed Policy ARNs to be attached to the created IAM Role | `list(any)` | `[]` | no |
| <a name="input_plan_allowed_subjects"></a> [plan\_allowed\_subjects](#input\_plan\_allowed\_subjects) | Exact OIDC `sub` claims allowed to assume the plan role, matched with StringEquals. Defaults to the repository's pull requests and default branch. | `list(string)` | `null` | no |
| <a name="input_plan_job_workflow_refs"></a> [plan\_job\_workflow\_refs](#input\_plan\_job\_workflow\_refs) | OIDC `job_workflow_ref` patterns for the plan role (StringLike). Null omits the workflow check. | `list(string)` | `null` | no |
| <a name="input_plan_kms_key_arns"></a> [plan\_kms\_key\_arns](#input\_plan\_kms\_key\_arns) | KMS key ARNs the plan role may decrypt and generate data keys with (an SSE-KMS state bucket needs both to write a lock file), e.g. the state bucket's key or the key of a secret in `plan_secret_arns`. | `list(string)` | `[]` | no |
| <a name="input_plan_role_name"></a> [plan\_role\_name](#input\_plan\_role\_name) | Name of the read-only plan IAM Role | `string` | `"github_actions_plan"` | no |
| <a name="input_plan_secret_arns"></a> [plan\_secret\_arns](#input\_plan\_secret\_arns) | Secrets Manager secret ARNs whose values the plan has to read (ReadOnlyAccess does not include secretsmanager:GetSecretValue). | `list(string)` | `[]` | no |
| <a name="input_plan_workflow_names"></a> [plan\_workflow\_names](#input\_plan\_workflow\_names) | Names of the workflows allowed to assume the plan role, matched exactly with the OIDC `workflow` claim (StringEquals). Null omits the name check. | `list(string)` | `null` | no |
| <a name="input_repository_name"></a> [repository\_name](#input\_repository\_name) | Github org and repository name (full path) to be allowed in OIDC | `string` | `""` | no |
| <a name="input_role_name"></a> [role\_name](#input\_role\_name) | IAM Role name to be created | `string` | `"github_actions"` | no |
| <a name="input_terraform_lock_table_arns"></a> [terraform\_lock\_table\_arns](#input\_terraform\_lock\_table\_arns) | ARNs of the DynamoDB state lock tables, when the backend locks with one. The plan role may take and release locks in them. | `list(string)` | `[]` | no |
| <a name="input_terraform_state_bucket_arns"></a> [terraform\_state\_bucket\_arns](#input\_terraform\_state\_bucket\_arns) | ARNs of the S3 buckets holding the Terraform state. The plan role gets read access to them and may write only `*.tflock` lock files. | `list(string)` | `[]` | no |
| <a name="input_workflow_names"></a> [workflow\_names](#input\_workflow\_names) | Names of the workflows allowed to assume the apply role, matched exactly with the OIDC `workflow` claim (StringEquals). Null omits the name check. | `list(string)` | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_oidc_provider_arn"></a> [oidc\_provider\_arn](#output\_oidc\_provider\_arn) | OIDC Provider ARN, created or looked up |
| <a name="output_plan_role_arn"></a> [plan\_role\_arn](#output\_plan\_role\_arn) | Read-only plan IAM Role ARN, null unless enable\_plan\_role is true |
| <a name="output_plan_role_name"></a> [plan\_role\_name](#output\_plan\_role\_name) | Read-only plan IAM Role name, null unless enable\_plan\_role is true |
| <a name="output_role_arn"></a> [role\_arn](#output\_role\_arn) | Github Actions IAM Role ARN (the admin role, trusted by allowed\_subjects) |
| <a name="output_role_name"></a> [role\_name](#output\_role\_name) | Github Actions IAM Role name (the admin role) |
<!-- END_TF_DOCS -->
