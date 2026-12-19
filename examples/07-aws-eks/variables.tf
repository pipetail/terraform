variable "region" {
  description = "AWS region to use with all resources"
  type        = string
  default     = "eu-west-1"
}

variable "name_prefix" {
  type        = string
  description = "name prefix to be used for unique resource names"
}

variable "vpc_cidr" {
  description = "VPC CIDR"
  type        = string
}

variable "subnets" {
  description = "VPC subnets CIDRs"
  type = object({
    public  = list(string)
    private = list(string)
  })
}

variable "api_allowed_cidrs" {
  description = "IPv4 CIDRs allowed to reach the public EKS API. An empty list keeps the API private."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "k8s_version" {
  description = "EKS / Kubernetes version"
  type        = string
}
