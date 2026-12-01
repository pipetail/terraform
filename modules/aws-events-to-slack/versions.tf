terraform {
  required_version = ">= 1.3.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.58.0, < 7.0.0"
    }
    http = {
      source  = "hashicorp/http"
      version = ">= 3.0, < 4.0.0"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3.0, < 4.0.0"
    }
  }
}
