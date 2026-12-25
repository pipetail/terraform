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

### Deny stored data

`ReadOnlyAccess` reads more than configuration: log events, table items, S3 objects, SecureString
parameters and queued messages. A pull request runs its own code in the plan, so
`plan_deny_data_reads = true` denies the plan role all of these. It keeps the state objects, the
lock tables, `plan_secret_arns`, `plan_ssm_parameter_arns` and `plan_object_arns`.

The state itself often holds secrets in plain text. When one bucket holds several states, name
those of this repository in `plan_state_object_arns`, or a plan can read the others.

Some configuration carries secrets too, such as the environment of a Lambda function or an ECS task
definition. A refresh of these resources needs the same calls, so the module leaves them open. Deny
them with `plan_denied_actions` when the configuration manages none:

```hcl
enable_plan_role            = true
terraform_state_bucket_arns = ["arn:aws:s3:::example-terraform-state"]
plan_state_object_arns      = ["arn:aws:s3:::example-terraform-state/infrastructure"]

plan_deny_data_reads = true
plan_denied_actions = [
  "ecs:DescribeTaskDefinition",
  "lambda:GetFunction",
  "lambda:GetFunctionConfiguration",
  "lambda:ListFunctions",
  "lambda:ListVersionsByFunction",
]
```

The denies cover the services above, not all that `ReadOnlyAccess` can read. Among others the plan
role still reads documents in OpenSearch (`es:ESHttpGet`), rows in Keyspaces (`cassandra:Select`) and
SimpleDB (`sdb:Select`), Athena results (`athena:GetQueryResults`, `athena:GetQueryResultsStream`),
S3 Tables and S3 Vectors (`s3tables:GetTableData`, `s3vectors:GetVectors`, `s3vectors:QueryVectors`),
container images (`ecr:GetDownloadUrlForLayer`) and CodeCommit code (`codecommit:GitPull`). Add those
of the services that the account uses to `plan_denied_actions`.

Only the plan role changes, so the apply role can always turn this off again. A plan that fails with
`explicit deny` names the action and the resource. Add the resource to the matching list.

### Limit who can plan

Anybody who can push a branch can change the plan workflow and use the plan role.
`plan_pull_request_actor_ids` limits pull request runs to the named people. A bot's pull request
then gets a plan only from a run that one of them started, for example by adding a label that the
workflow listens to. That run executes the code of the pull request with the plan role, so read the
diff, workflow files and new modules or providers included, before adding the label.
`gh api users/<login> --jq .id` prints the id.

## Repositories with ids in the subject

GitHub adds the owner and repository ids to the `sub` claim of a repository that was
[created, renamed or transferred after 15 July 2026](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims)
or that opted in. The default trust, built from `repository_name`, matches none of its tokens. Set
the ids and the defaults of both roles trust both forms, each exactly:

```hcl
repository_name = "example-org/example-repo"
repository_ids  = { owner_id = "123456", repository_id = "456789" }
```

`gh api repos/example-org/example-repo --jq '.owner.id, .id'` prints the two ids. Set them before a
rename, a transfer or the opt-in, or the apply role is locked out of the run that would repair it.

## Restrict the apply role

By default every job on the default branch can assume the apply role. Three inputs narrow it:

- `allowed_subjects = ["repo:example-org/example-repo:environment:production"]` takes only jobs of
  that GitHub environment. Limit the environment to the default branch in GitHub, because this
  subject no longer names a branch.
- `workflow_names = ["terraform-apply"]` takes only workflows with that `name:`.
- `job_workflow_refs` takes only the named workflow files, see below. GitHub documents this claim for
  jobs that use a reusable workflow, so check the token of an ordinary job before relying on it.

A token that does not match gets `Not authorized to perform sts:AssumeRoleWithWebIdentity`, and no
workflow can repair the trust any more. An account administrator then sets the trust policy of the
role back by hand, and the fix has to be merged before the next apply.

A session of either role lasts at most one hour, the lowest maximum that IAM allows.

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
| <a name="input_plan_denied_actions"></a> [plan\_denied\_actions](#input\_plan\_denied\_actions) | Further actions denied to the plan role when `plan_deny_data_reads` is true, e.g. `lambda:GetFunction` if the configuration manages no Lambda function. | `list(string)` | `[]` | no |
| <a name="input_plan_deny_data_reads"></a> [plan\_deny\_data\_reads](#input\_plan\_deny\_data\_reads) | Deny the plan role the stored data that ReadOnlyAccess can read: secret values, SecureString parameters, S3 objects, table items, log events, database logs, queued messages, and command and console output. State objects, lock tables, `plan_secret_arns`, `plan_ssm_parameter_arns` and `plan_object_arns` stay readable. A plan that reads anything else fails. | `bool` | `false` | no |
| <a name="input_plan_job_workflow_refs"></a> [plan\_job\_workflow\_refs](#input\_plan\_job\_workflow\_refs) | OIDC `job_workflow_ref` patterns for the plan role (StringLike). Null omits the workflow check. | `list(string)` | `null` | no |
| <a name="input_plan_kms_key_arns"></a> [plan\_kms\_key\_arns](#input\_plan\_kms\_key\_arns) | KMS key ARNs the plan role may decrypt and generate data keys with (an SSE-KMS state bucket needs both to write a lock file), e.g. the state bucket's key or the key of a secret in `plan_secret_arns`. | `list(string)` | `[]` | no |
| <a name="input_plan_object_arns"></a> [plan\_object\_arns](#input\_plan\_object\_arns) | ARNs of further S3 objects the plan reads when `plan_deny_data_reads` is true, e.g. those behind `aws_s3_object` resources and data sources. | `list(string)` | `[]` | no |
| <a name="input_plan_pull_request_actor_ids"></a> [plan\_pull\_request\_actor\_ids](#input\_plan\_pull\_request\_actor\_ids) | Numeric GitHub user ids whose pull request runs may assume the plan role. Runs of anybody else, bots included, get no plan. Null lets every pull request of the repository plan. Other subjects are not affected. | `list(string)` | `null` | no |
| <a name="input_plan_role_name"></a> [plan\_role\_name](#input\_plan\_role\_name) | Name of the read-only plan IAM Role | `string` | `"github_actions_plan"` | no |
| <a name="input_plan_secret_arns"></a> [plan\_secret\_arns](#input\_plan\_secret\_arns) | Secrets Manager secret ARNs whose values the plan has to read (ReadOnlyAccess does not include secretsmanager:GetSecretValue). | `list(string)` | `[]` | no |
| <a name="input_plan_ssm_parameter_arns"></a> [plan\_ssm\_parameter\_arns](#input\_plan\_ssm\_parameter\_arns) | ARNs of the SecureString parameters the plan decrypts when `plan_deny_data_reads` is true. A refresh of an `aws_ssm_parameter` resource or data source decrypts its value. | `list(string)` | `[]` | no |
| <a name="input_plan_state_object_arns"></a> [plan\_state\_object\_arns](#input\_plan\_state\_object\_arns) | ARNs of the state objects the plan reads, e.g. `arn:aws:s3:::example-terraform-state/infrastructure`. Set it with `plan_deny_data_reads` when the state bucket also holds states of others. Null means every object in `terraform_state_bucket_arns`. | `list(string)` | `null` | no |
| <a name="input_repository_ids"></a> [repository\_ids](#input\_repository\_ids) | Numeric GitHub ids of the repository and its owner. A repository created, renamed or transferred after 15 July 2026 signs them in its `sub` claim (`repo:org@1/repo@2:...`), and without them the default trust matches none of its tokens. With them the default trust takes both forms. `allowed_subjects` and `plan_allowed_subjects` are used as written. | <pre>object({<br/>    owner_id      = string<br/>    repository_id = string<br/>  })</pre> | `null` | no |
| <a name="input_repository_name"></a> [repository\_name](#input\_repository\_name) | Github org and repository name (full path) to be allowed in OIDC | `string` | `""` | no |
| <a name="input_role_name"></a> [role\_name](#input\_role\_name) | IAM Role name to be created | `string` | `"github_actions"` | no |
| <a name="input_terraform_lock_table_arns"></a> [terraform\_lock\_table\_arns](#input\_terraform\_lock\_table\_arns) | ARNs of the DynamoDB state lock tables, when the backend locks with one. The plan role may take and release locks in them. | `list(string)` | `[]` | no |
| <a name="input_terraform_state_bucket_arns"></a> [terraform\_state\_bucket\_arns](#input\_terraform\_state\_bucket\_arns) | ARNs of the S3 buckets holding the Terraform state. The plan role gets read access to them and may write only `*.tflock` lock files. | `list(string)` | `[]` | no |
| <a name="input_workflow_names"></a> [workflow\_names](#input\_workflow\_names) | Exact OIDC `workflow` claims, the `name:` of a workflow, allowed to assume the apply role (StringEquals). Null omits the check. Before a rename, apply a list with both names. | `list(string)` | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_oidc_provider_arn"></a> [oidc\_provider\_arn](#output\_oidc\_provider\_arn) | OIDC Provider ARN, created or looked up |
| <a name="output_plan_role_arn"></a> [plan\_role\_arn](#output\_plan\_role\_arn) | Read-only plan IAM Role ARN, null unless enable\_plan\_role is true |
| <a name="output_plan_role_name"></a> [plan\_role\_name](#output\_plan\_role\_name) | Read-only plan IAM Role name, null unless enable\_plan\_role is true |
| <a name="output_role_arn"></a> [role\_arn](#output\_role\_arn) | Github Actions IAM Role ARN (the admin role, trusted by allowed\_subjects) |
| <a name="output_role_name"></a> [role\_name](#output\_role\_name) | Github Actions IAM Role name (the admin role) |
<!-- END_TF_DOCS -->
