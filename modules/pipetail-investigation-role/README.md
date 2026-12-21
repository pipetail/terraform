# pipetail-investigation-role

One pipetail IAM role can assume this role with the session name `gate-host-agent`.
The inline policy allows inventory reads, CloudTrail event lookups, CloudWatch
metrics and Logs Insights queries.
It denies other actions even if a resource policy grants them. API Gateway reads
cover only the REST and HTTP/WebSocket API collections.

Investigators can list S3 keys and parameter names. They cannot read objects,
parameter or secret values, database items, queue messages or API keys. Inventory
calls that return environment variables or launch template user data are excluded.
Use Lambda event source mappings and log group names to identify functions.
Neither covers every function. Log events and CloudTrail records can contain
sensitive data. Redact sensitive values before logging them.

## Usage

```hcl
module "pipetail_investigation_role" {
  source = "github.com/pipetail/terraform//modules/pipetail-investigation-role?ref=pipetail-investigation-role-v2.0.0"
}
```

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.2.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 4.0.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 4.0.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_iam_role.investigation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.investigation_reads](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_principal_arn"></a> [principal\_arn](#input\_principal\_arn) | ARN of the IAM role allowed to assume this role | `string` | `"arn:aws:iam::680177765279:role/gate-host-agent"` | no |
| <a name="input_role_name"></a> [role\_name](#input\_role\_name) | Name of the IAM role to create | `string` | `"pipetailInvestigation"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags to apply to the IAM role | `map(string)` | `{}` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_role_arn"></a> [role\_arn](#output\_role\_arn) | ARN of the created role |
<!-- END_TF_DOCS -->
