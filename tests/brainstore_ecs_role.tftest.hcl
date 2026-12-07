mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name                = "bt-test"
  vpc_id                         = "vpc-12345678"
  kms_key_arn                    = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
  brainstore_s3_bucket_arn       = "arn:aws:s3:::bt-test-brainstore"
  database_secret_arn            = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database"
  code_bundle_s3_bucket_arn      = "arn:aws:s3:::bt-test-code-bundles"
  lambda_responses_s3_bucket_arn = "arn:aws:s3:::bt-test-lambda-responses"
  enable_quarantine_vpc          = false
}

run "brainstore_role_unchanged_without_ecs" {
  command = plan
  module { source = "./modules/services-common" }

  assert {
    condition = (
      !strcontains(aws_iam_role.brainstore_role.assume_role_policy, "ecs-tasks.amazonaws.com") &&
      length(aws_iam_role_policy_attachment.brainstore_ecs_container_instance) == 0
    )
    error_message = "Without Brainstore on ECS, the Brainstore role must not trust ECS tasks or get the ECS container instance policy."
  }
}

run "brainstore_role_runs_on_ecs" {
  command = plan
  module { source = "./modules/services-common" }

  variables {
    enable_brainstore_ecs = true
  }

  assert {
    condition = (
      contains([for s in jsondecode(aws_iam_role.brainstore_role.assume_role_policy).Statement : s.Principal.Service if can(s.Principal.Service)], "ecs-tasks.amazonaws.com") &&
      aws_iam_role_policy_attachment.brainstore_ecs_container_instance[0].policy_arn == "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
    )
    error_message = "With Brainstore on ECS, the Brainstore role must trust ECS tasks and act as an ECS container instance role."
  }
}
