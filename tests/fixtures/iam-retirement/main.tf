terraform {
  required_version = ">= 1.17.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "endpoint" {
  type = string
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "offline"
  secret_key                  = "offline"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  max_retries                 = 0
  endpoints {
    iam = var.endpoint
    sts = var.endpoint
  }
}

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

module "iam" {
  source = "./iam"
}

resource "terraform_data" "iam_ownership_mode" {
  input = true
}

resource "terraform_data" "iam_cutover" {
  count = 1
  input = true
}

resource "terraform_data" "external_iam_requirements" {
  count = 1
  input = "retired"

  lifecycle {
    precondition {
      condition     = startswith(module.iam.customer_arn, "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/") && data.aws_region.current.region == "us-east-1"
      error_message = "The fixture must resolve a customer role in the simulated account and region."
    }
  }
}
