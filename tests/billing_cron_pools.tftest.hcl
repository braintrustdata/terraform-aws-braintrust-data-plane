# Dedicated compute gives BillingCron the pools cluster, and leaves it unchanged
# when off. Its GetMetricData policy lives in modules/iam; see
# brainstore_ecs_role.tftest.hcl.

mock_provider "aws" {
  source = "./tests/mocks/aws"
}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  braintrust_org_name         = "test-org"
  deployment_name             = "bt-test"
  lambda_version_tag_override = "test-version"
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
  api_security_group_id       = "sg-api"
  function_tools_secret_key   = "function-tools-secret"
  use_quarantine_vpc          = false

  automation_cron_role_arn          = "arn:aws:iam::123456789012:role/bt-test-AutomationCronRole"
  billing_cron_role_arn             = "arn:aws:iam::123456789012:role/bt-test-BillingCronRole"
  catchup_etl_role_arn              = "arn:aws:iam::123456789012:role/bt-test-CatchupETLRole"
  automation_cron_schedule_role_arn = "arn:aws:iam::123456789012:role/bt-test-AutomationCronScheduleRole"
  billing_cron_schedule_role_arn    = "arn:aws:iam::123456789012:role/bt-test-BillingCronScheduleRole"
  catchup_etl_schedule_role_arn     = "arn:aws:iam::123456789012:role/bt-test-CatchupETLScheduleRole"
  migrate_database_role_arn         = "arn:aws:iam::123456789012:role/bt-test-MigrateDatabaseFunctionRole"
}

run "billing_cron_unchanged_without_dedicated_compute" {
  command = plan
  module { source = "./modules/services" }

  assert {
    condition     = !contains(keys(aws_lambda_function.billing_cron.environment[0].variables), "BRAINSTORE_ECS_CLUSTER_NAME")
    error_message = "BillingCron must not change without dedicated compute."
  }
}

run "billing_cron_gets_the_pools_cluster" {
  command = plan
  module { source = "./modules/services" }

  variables {
    brainstore_pools_env_vars = {
      BRAINSTORE_ECS_CLUSTER_NAME          = "bt-test-dedicated-pools"
      BRAINSTORE_MANAGED_POOL_ECS_CLUSTERS = "bt-test-dedicated-pools"
      BRAINSTORE_NEW_POOL_ECS_CLUSTER      = "bt-test-dedicated-pools"
    }
  }

  assert {
    condition     = aws_lambda_function.billing_cron.environment[0].variables["BRAINSTORE_MANAGED_POOL_ECS_CLUSTERS"] == "bt-test-dedicated-pools"
    error_message = "BillingCron must get the pools cluster with dedicated compute."
  }
}
