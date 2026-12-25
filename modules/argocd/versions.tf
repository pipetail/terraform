terraform {
  required_version = ">= 1.2.0"
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.8.0, < 4.0.0"
    }
  }
}
