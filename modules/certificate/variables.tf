variable "zone_id" {
  description = "Route53 zone id for the validation records. Required unless create_validation_records is false."
  type        = string
  default     = null
}

variable "ttl" {
  description = "TTL for the DNS record"
  default     = 60
  type        = number
}

variable "domain_name" {
  type        = string
  description = "domain_name to be used with the certificate"
}

variable "subject_alternative_names" {
  description = "Set of domains that should be SANs in the issued certificate"
  type        = list(string)
  default     = []
}

variable "create_virginia_certificate" {
  description = "Request a second copy of the certificate in us-east-1 for CloudFront"
  type        = bool
  default     = true
}

variable "create_validation_records" {
  description = "Create the DNS validation records in zone_id. Set false when another certificate for the same names already owns them, or when the zone is outside Route53. The validation_records output then lists what must exist."
  type        = bool
  default     = true
}

variable "wait_for_validation" {
  description = "Block until ACM issues the certificate. Set false when the records are created outside Terraform after this apply. An ARN that is not issued yet cannot be attached to a listener or a distribution."
  type        = bool
  default     = true
}
