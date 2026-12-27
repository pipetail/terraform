# terraform

Terraform modules that [pipetail](https://pipetail.io) runs in production, each released and versioned on its own, plus the examples and CI that prove them.

Pin a module by its release tag. Modules carry `terraform test` suites under `tests/`, and most examples are applied to a real account every week.

## Modules

| Module | What it creates | Latest | Example |
|---|---|---|---|
| [`argocd`](modules/argocd) | Argo CD Helm release with the local admin off, no shell access and no secrets in its values | `argocd-v1.0.0` | none yet |
| [`aws-account-baseline`](modules/aws-account-baseline) | Account-wide security settings: EBS encryption, IMDSv2, S3 public access block, Access Analyzer, password policy, GuardDuty | `aws-account-baseline-v1.0.0` | [05](examples/05-aws-complete) |
| [`aws-bootstrap`](modules/aws-bootstrap) | S3 state bucket with access logging, optional DynamoDB lock table | `aws-bootstrap-v1.2.0` | [06](examples/06-minimal-aws-terraform-bootstrap) |
| [`aws-events-to-slack`](modules/aws-events-to-slack) | Lambda that forwards AWS Health, maintenance, budget and security events to Slack | `aws-events-to-slack-v2.3.0` | [05](examples/05-aws-complete) |
| [`cloudtrail`](modules/cloudtrail) | Multi-region CloudTrail to an encrypted S3 bucket and CloudWatch Logs | `cloudtrail-v1.1.0` | [08](examples/08-aws-audit-logging) |
| [`github-oidc`](modules/github-oidc) | GitHub Actions OIDC provider, a role trusted only by named subjects, and an optional read-only plan role | `github-oidc-v1.3.0` | [03](examples/03-aws-github-actions-oidc) |
| [`iam-mfa-group`](modules/iam-mfa-group) | IAM group that refuses its members everything without MFA, except setting it up | `iam-mfa-group-v1.0.0` | none |
| [`pipetail-cloud-health-ingest`](modules/pipetail-cloud-health-ingest) | EventBridge rule that sends AWS Health events to pipetail.cloud | `pipetail-cloud-health-ingest-v2.1.0` | none |
| [`pipetail-cloud-role`](modules/pipetail-cloud-role) | Read-only cross-account role for pipetail.cloud, trusted with an external id | `pipetail-cloud-role-v2.8.1` | none |
| [`pipetail-investigation-role`](modules/pipetail-investigation-role) | Cross-account investigation role with an allowlist for inventory, metrics, logs and audit events | `pipetail-investigation-role-v2.0.0` | none |
| [`prometheus-heartbeat`](modules/prometheus-heartbeat) | CloudWatch alarm that fires when a cluster's Alertmanager stops publishing its heartbeat | `prometheus-heartbeat-v1.0.0` | none yet |
| [`slack-alert-topic`](modules/slack-alert-topic) | SNS topic that carries CloudWatch alarms and RDS events of one Region to the `aws-events-to-slack` function | `slack-alert-topic-v1.0.0` | none yet |

After each release, Renovate opens a PR that updates the "Latest" column and the `?ref=` pins in the module READMEs. To update them by hand, run `git tag --list | node .github/scripts/readme-pins.mjs`.

The `eks`, `kms`, `certificate`, `cluster-autoscaler` and `wireguard-ec2` modules are retired. Existing release tags still work, but callers tracking `master` must switch to a tag or migrate to the public EKS, KMS and ACM modules from `terraform-aws-modules`, the Cluster Autoscaler Helm chart or an EC2 instance running WireGuard.

## Using a module

Pin the module's own release tag:

```hcl
module "github_oidc" {
  source = "github.com/pipetail/terraform//modules/github-oidc?ref=github-oidc-v1.3.0"

  repository_name = "example-org/example-repo"
}
```

Each module is released as `<module>-vX.Y.Z` when a change to it lands on `master`. The version bump comes from the squash-merged PR title: `fix(<module>):` is a patch, `feat(<module>):` a minor, and `!` or a `BREAKING CHANGE:` footer a major. A PR whose title scope does not match the one module it changes fails CI. Changes to a module's `.md` files or `tests/` directory are not released.

`aws-events-to-slack`, `pipetail-cloud-role` and `pipetail-cloud-health-ingest` keep their own release workflows. The repo-wide `v0.0.x` tags are no longer cut.

## Examples

Each example is its own Terraform root with its own state. PRs get a `terraform plan` for every example they affect. A merge applies it, except for example 05, which is plan-only.

| Example | What it shows | Proven by |
|---|---|---|
| [01-minimal-aws-cloudformation-bootstrap](examples/01-minimal-aws-cloudformation-bootstrap) | State backend created with CloudFormation. Legacy: prefer 06. | weekly apply |
| [02-minimal-gcp-tf-bootstrap](examples/02-minimal-gcp-tf-bootstrap) | GCP state bucket and the project services it needs | weekly apply |
| [03-aws-github-actions-oidc](examples/03-aws-github-actions-oidc) | CI role for GitHub Actions without static keys | weekly apply |
| [05-aws-complete](examples/05-aws-complete) | A full account: EKS, Aurora, ElastiCache, ALB, CloudTrail, flow logs, budgets | plan on every PR |
| [06-minimal-aws-terraform-bootstrap](examples/06-minimal-aws-terraform-bootstrap) | State backend created with Terraform and the `aws-bootstrap` module | weekly apply, then destroy |
| [08-aws-audit-logging](examples/08-aws-audit-logging) | Multi-region CloudTrail to S3 and CloudWatch Logs, encrypted with a customer managed KMS key | weekly apply |

## How changes are checked

- [docs/ci.md](docs/ci.md): the workflows, pre-commit hooks, lock files and Renovate.
- [docs/policies.md](docs/policies.md): the custom conftest policies, tflint and checkov.
- [docs/conventions.md](docs/conventions.md): repository layout, state locking, state migrations and naming.

## Contributing

Install the hooks once with `pre-commit install`. They run on the files each commit changes. CI runs the same hooks on every PR, plus the policy checks on the whole tree and every module's `terraform test` suite.

PR titles follow [Conventional Commits](https://www.conventionalcommits.org) and name the module they change as the scope.

Thanks to [@vranystepan](https://github.com/vranystepan) and [@vdovhanych](https://github.com/vdovhanych).
