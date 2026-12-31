# pipetail-cloud-role

Creates the read-only IAM role that pipetail.cloud assumes to scan an AWS account.
The caller's `aws:PrincipalArn` must match one of the configured portal roles, and each
call must carry the external ID generated for this connection. Recreating a role under
the same name preserves access. Set `portal_role_names` to replace the default list.

The inline policy lists the actions the scans call. After apply, paste the `role_arn`
output into pipetail.cloud. The Cost Explorer calls the scans make through this role are billed
per request to the scanned account. The role limits API Gateway reads to the REST API list.

The role explicitly denies reads of Secrets Manager secret values, S3 object contents,
CloudWatch Logs event contents, Lambda function configuration, EC2 launch template data
and API Gateway stage variables. The scan still reads inventory, findings, DNS records,
tags and cost data.

## Usage

```hcl
module "pipetail_cloud_role" {
  source = "github.com/pipetail/terraform//modules/pipetail-cloud-role?ref=pipetail-cloud-role-v3.0.0"

  external_id = "example-external-id"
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
| [aws_iam_role.pipetail_cloud](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.scan_read](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_external_id"></a> [external\_id](#input\_external\_id) | External ID minted by pipetail.cloud for this account connection. Unique per connected account — copy it from the portal's Connect account flow. | `string` | n/a | yes |
| <a name="input_portal_aws_account_id"></a> [portal\_aws\_account\_id](#input\_portal\_aws\_account\_id) | AWS account ID pipetail.cloud assumes this role from | `string` | `"680177765279"` | no |
| <a name="input_portal_role_names"></a> [portal\_role\_names](#input\_portal\_role\_names) | Portal IAM role names allowed to assume the scan role, with pipetail-cloud-scanner reserved for the scanner. | `list(string)` | <pre>[<br/>  "pipetail-cloud-api",<br/>  "pipetail-cloud-scanner"<br/>]</pre> | no |
| <a name="input_role_name"></a> [role\_name](#input\_role\_name) | Name of the IAM role to create | `string` | `"pipetailCloud"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags to apply to the IAM role | `map(string)` | `{}` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_role_arn"></a> [role\_arn](#output\_role\_arn) | ARN of the created role — paste this into pipetail.cloud to complete the connection |
| <a name="output_role_name"></a> [role\_name](#output\_role\_name) | Name of the created role |
<!-- END_TF_DOCS -->
