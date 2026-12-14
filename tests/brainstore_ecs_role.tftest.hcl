mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  region          = "us-east-1"
  account_id      = "123456789012"
  deployment_name = "bt-test"

  created_resources = {
    kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    database_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database"
    database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database-url"
    function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
    redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore"
    code_bundle_s3_bucket_arn         = "arn:aws:s3:::bt-test-code-bundles"
    lambda_responses_s3_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses"
  }

  brainstore_deployment_log_group_arn = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
  brainstore_asg_names                = ["bt-test-brainstore-reader-123"]
}

run "brainstore_role_unchanged_without_ecs" {
  command = plan
  module { source = "./modules/iam" }

  assert {
    condition = (
      !contains([for s in jsondecode(aws_iam_role.brainstore[0].assume_role_policy).Statement : s.Principal.Service if can(s.Principal.Service)], "ecs-tasks.amazonaws.com") &&
      length(aws_iam_role_policy_attachment.brainstore_ecs_container_instance) == 0
    )
    error_message = "Without Brainstore on ECS, the Brainstore role must not trust ECS tasks or get the ECS container instance policy."
  }
}

run "brainstore_role_runs_on_ecs" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    enable_brainstore_ecs = true
  }

  assert {
    condition = (
      contains([for s in jsondecode(aws_iam_role.brainstore[0].assume_role_policy).Statement : s.Principal.Service if can(s.Principal.Service)], "ecs-tasks.amazonaws.com") &&
      aws_iam_role_policy_attachment.brainstore_ecs_container_instance[0].policy_arn == "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
    )
    error_message = "With Brainstore on ECS, the Brainstore role must trust ECS tasks and act as an ECS container instance role."
  }
}

run "billing_cron_unchanged_without_dedicated_compute" {
  command = plan
  module { source = "./modules/iam" }

  assert {
    condition     = length(aws_iam_role_policy.billing_cron_pool_metrics) == 0
    error_message = "Without dedicated compute, BillingCron must not get the pool metrics policy."
  }
}

run "billing_cron_reads_pool_metrics" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    enable_brainstore_dedicated_compute = true
  }

  assert {
    condition = (
      length(aws_iam_role_policy.billing_cron_pool_metrics) == 1 &&
      jsondecode(aws_iam_role_policy.billing_cron_pool_metrics[0].policy).Statement[0].Action == "cloudwatch:GetMetricData"
    )
    error_message = "With dedicated compute, BillingCron must be able to read the pools cluster metrics."
  }
}
