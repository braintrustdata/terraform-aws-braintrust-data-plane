terraform {
  required_version = ">= 1.10.0"
  required_providers {
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.4.0"
    }
    http = {
      source  = "hashicorp/http"
      version = "~> 3.3"
    }
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.37.0, < 7.0.0"
    }
  }
}
