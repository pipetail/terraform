resource "aws_acm_certificate" "main" {
  #checkov:skip=CKV2_AWS_71: Wildcard certificates are intentionally supported
  domain_name       = var.domain_name
  validation_method = "DNS"

  subject_alternative_names = var.subject_alternative_names

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate" "virginia" {
  #checkov:skip=CKV2_AWS_71: Wildcard certificates are intentionally supported
  count = var.create_virginia_certificate ? 1 : 0

  provider          = aws.virginia
  domain_name       = var.domain_name
  validation_method = "DNS"

  subject_alternative_names = var.subject_alternative_names

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "validation" {
  for_each = var.create_validation_records ? {
    for dvo in aws_acm_certificate.main.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  } : {}

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = var.ttl
  type            = each.value.type
  zone_id         = var.zone_id
}

resource "aws_acm_certificate_validation" "main" {
  count = var.wait_for_validation ? 1 : 0

  certificate_arn         = aws_acm_certificate.main.arn
  validation_record_fqdns = [for record in aws_route53_record.validation : record.fqdn]
}

# ACM issues the same validation CNAME for a domain in every region of an
# account, so the records created for the regional certificate validate this one.
resource "aws_acm_certificate_validation" "virginia" {
  count = var.create_virginia_certificate && var.wait_for_validation ? 1 : 0

  provider                = aws.virginia
  certificate_arn         = aws_acm_certificate.virginia[0].arn
  validation_record_fqdns = [for record in aws_route53_record.validation : record.fqdn]
}
