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
  for_each = { api_handler = "customer-api", brainstore = "customer-brainstore" }
  name     = each.value
}

data "aws_iam_instance_profile" "external" {
  count = 1
  name  = "customer-brainstore"
}

output "customer_arn" {
  value = data.aws_iam_role.external["api_handler"].arn

  precondition {
    condition     = data.aws_iam_instance_profile.external[0].role_id == data.aws_iam_role.external["brainstore"].unique_id
    error_message = "The fixture's instance profile must contain the customer Brainstore role."
  }
}
