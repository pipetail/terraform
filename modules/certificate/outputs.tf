output "certificate_arn" {
  value       = var.wait_for_validation ? aws_acm_certificate_validation.main[0].certificate_arn : aws_acm_certificate.main.arn
  description = "ACM certificate ARN"
}

output "virginia_certificate_arn" {
  value       = var.create_virginia_certificate ? (var.wait_for_validation ? aws_acm_certificate_validation.virginia[0].certificate_arn : aws_acm_certificate.virginia[0].arn) : null
  description = "ARN of the us-east-1 copy of the ACM certificate, for CloudFront. Null when create_virginia_certificate is false."
}

output "validation_records" {
  value = {
    for dvo in aws_acm_certificate.main.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  }
  description = "DNS records ACM validates and renews the certificate by, keyed by domain name. Keep them for as long as the certificate is in use."
}
