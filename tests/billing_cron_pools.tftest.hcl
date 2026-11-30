# Dedicated compute gives BillingCron the pools cluster and GetMetricData, and
# leaves it unchanged when off.

mock_provider "aws" {
  source = "./tests/mocks/aws"
}

mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  # Root module inputs.
  primary_org_name            = "test-org"
  brainstore_license_key      = "test-license"
  lambda_version_tag_override = "test-version"

  # modules/services inputs.
  braintrust_org_name         = "test-org"
  deployment_name             = "bt-test"
  vpc_id                      = "vpc-12345678"
  service_subnet_ids          = ["subnet-1", "subnet-2", "subnet-3"]
  postgres_username           = "postgres"
  postgres_password           = "password"
  postgres_host               = "db.example.internal"
  use_redis_replication_group = false
  redis_host                  = "redis.example.internal"
  redis_port                  = "6379"
  whitelisted_origins         = []
  code_bundle_bucket_arn      = "arn:aws:s3:::bt-test-code-bundles"
  lambda_responses_bucket_arn = "arn:aws:s3:::bt-test-lambda-responses"
  api_security_group_id       = "sg-api"
  api_handler_role_arn        = "arn:aws:iam::123456789012:role/bt-test-APIHandlerRole"
  function_tools_secret_key   = "function-tools-secret"
  enable_ecs_api              = false
  use_quarantine_vpc          = false
}

run "billing_cron_unchanged_without_dedicated_compute" {
  command = plan
  module { source = "./modules/services" }

  assert {
    condition = (
      length(aws_iam_role_policy.billing_cron_pool_metrics) == 0
      && !contains(keys(aws_lambda_function.billing_cron.environment[0].variables), "BRAINSTORE_ECS_CLUSTER_NAME")
    )
    error_message = "BillingCron must not change without dedicated compute."
  }
}

run "billing_cron_reads_pool_metrics" {
  command = plan
  module { source = "./modules/services" }

  variables {
    enable_brainstore_dedicated_compute = true
    brainstore_pools_env_vars = {
      BRAINSTORE_ECS_CLUSTER_NAME          = "bt-test-dedicated-pools"
      BRAINSTORE_MANAGED_POOL_ECS_CLUSTERS = "bt-test-dedicated-pools"
      BRAINSTORE_NEW_POOL_ECS_CLUSTER      = "bt-test-dedicated-pools"
    }
  }

  assert {
    condition = (
      length(aws_iam_role_policy.billing_cron_pool_metrics) == 1
      && aws_lambda_function.billing_cron.environment[0].variables["BRAINSTORE_MANAGED_POOL_ECS_CLUSTERS"] == "bt-test-dedicated-pools"
    )
    error_message = "BillingCron must get the pools cluster and GetMetricData with dedicated compute."
  }
}
