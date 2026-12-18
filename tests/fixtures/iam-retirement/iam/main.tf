terraform {
  required_version = ">= 1.17.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

data "aws_iam_role" "external" {
  for_each = toset(["api_handler"])
  name     = "customer-api"
}


output "customer_arn" {
  value = data.aws_iam_role.external["api_handler"].arn
}
