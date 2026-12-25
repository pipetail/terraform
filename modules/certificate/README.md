# certificate

Requests an ACM certificate for `domain_name` and any `subject_alternative_names` with DNS
validation, writes the validation records into a Route 53 hosted zone, and waits until the
certificate is issued. It requests the same certificate a second time through the `aws.virginia`
provider, which must point at us-east-1, for services such as CloudFront that only accept
certificates from that Region. ACM gives both copies the same validation records, so the module
waits on the us-east-1 copy as well, and `virginia_certificate_arn` is known only once it is issued.

## Usage

```hcl
module "certificate" {
  source = "github.com/pipetail/terraform//modules/certificate?ref=certificate-v1.0.2"

  providers = {
    aws          = aws
    aws.virginia = aws.virginia
  }

  zone_id     = "Z0123456789EXAMPLE"
  domain_name = "example.com"
}
```

### One Region only

Set `create_virginia_certificate = false` for a certificate that only a load balancer uses. The
module still declares `aws.virginia`, so pass any configured provider for it:

```hcl
provider "aws" {
  region = "eu-west-1"
}

module "certificate" {
  source = "github.com/pipetail/terraform//modules/certificate?ref=certificate-v1.0.2"

  providers = {
    aws          = aws
    aws.virginia = aws
  }

  zone_id                     = "Z0123456789EXAMPLE"
  domain_name                 = "example.com"
  create_virginia_certificate = false
}
```

A certificate for the same names in one more Region of the account shares the validation records of
the first one. Leave `create_validation_records` on in exactly one call, the one that is removed last,
because ACM renews every copy by these records.

## Example

[examples/05-aws-complete](../../examples/05-aws-complete/certificates.tf) requests a wildcard
certificate for its hosted zone with this module.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.0.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 4.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 4.0, < 7.0.0 |
| <a name="provider_aws.virginia"></a> [aws.virginia](#provider\_aws.virginia) | >= 4.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_acm_certificate.main](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate) | resource |
| [aws_acm_certificate.virginia](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate) | resource |
| [aws_acm_certificate_validation.main](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate_validation) | resource |
| [aws_acm_certificate_validation.virginia](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate_validation) | resource |
| [aws_route53_record.validation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_create_validation_records"></a> [create\_validation\_records](#input\_create\_validation\_records) | Create the DNS validation records in zone\_id. Set false when another certificate for the same names already owns them, or when the zone is outside Route53. The validation\_records output then lists what must exist. | `bool` | `true` | no |
| <a name="input_create_virginia_certificate"></a> [create\_virginia\_certificate](#input\_create\_virginia\_certificate) | Request a second copy of the certificate in us-east-1 for CloudFront | `bool` | `true` | no |
| <a name="input_domain_name"></a> [domain\_name](#input\_domain\_name) | domain\_name to be used with the certificate | `string` | n/a | yes |
| <a name="input_subject_alternative_names"></a> [subject\_alternative\_names](#input\_subject\_alternative\_names) | Set of domains that should be SANs in the issued certificate | `list(string)` | `[]` | no |
| <a name="input_ttl"></a> [ttl](#input\_ttl) | TTL for the DNS record | `number` | `60` | no |
| <a name="input_wait_for_validation"></a> [wait\_for\_validation](#input\_wait\_for\_validation) | Block until ACM issues the certificate. Set false when the records are created outside Terraform after this apply. An ARN that is not issued yet cannot be attached to a listener or a distribution. | `bool` | `true` | no |
| <a name="input_zone_id"></a> [zone\_id](#input\_zone\_id) | Route53 zone id for the validation records. Required unless create\_validation\_records is false. | `string` | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_certificate_arn"></a> [certificate\_arn](#output\_certificate\_arn) | ACM certificate ARN |
| <a name="output_validation_records"></a> [validation\_records](#output\_validation\_records) | DNS records ACM validates and renews the certificate by, keyed by domain name. Keep them for as long as the certificate is in use. |
| <a name="output_virginia_certificate_arn"></a> [virginia\_certificate\_arn](#output\_virginia\_certificate\_arn) | ARN of the us-east-1 copy of the ACM certificate, for CloudFront. Null when create\_virginia\_certificate is false. |
<!-- END_TF_DOCS -->
