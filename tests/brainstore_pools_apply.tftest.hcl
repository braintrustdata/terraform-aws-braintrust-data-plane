# Pool module checks on values known only after apply: the pool sync gate and
# the ECS API pool permissions. Sync invocations carry the base revisions, so a
# new revision reruns them, and only a finished sync releases the API.

mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/bt-test-pools" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/bt-test-pools" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/bt-test-pools-01/abc123" }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-test-pools-01/abc123/def456" }
  }
  mock_resource "aws_autoscaling_group" {
    defaults = { arn = "arn:aws:autoscaling:us-east-1:123456789012:autoScalingGroup:abc:autoScalingGroupName/bt-test-brainstore-pool" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { revision = 3 }
  }
  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:function:bt-test-pools" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-east-1:123456789012:rule/bt-test-brainstore-pool-cron" }
  }
  mock_resource "aws_lambda_invocation" {
    defaults = {
      result = "{\"synced_pools\":[],\"skipped_pools\":[],\"pending_pools\":[]}"
    }
  }
}
mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code   = 200
      response_body = "lambda/BrainstorePoolDeployment/versions/a1b2c3d4e5f6.zip"
    }
  }
}

variables {
  deployment_name                       = "bt-test"
  kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
  vpc_id                                = "vpc-11111111111111111"
  private_subnet_ids                    = ["subnet-11111111111111111", "subnet-22222222222222222", "subnet-33333333333333333"]
  brainstore_instance_security_group_id = "sg-brainstore"
  authorized_security_groups            = { "API" = "sg-api" }
  brainstore_version                    = "v2.24.0"
  braintrust_api_url                    = "http://api.internal"
  monitoring_telemetry                  = "status"
  brainstore_s3_bucket_arn              = "arn:aws:s3:::bt-test-brainstore"
  lambda_responses_s3_bucket_arn        = "arn:aws:s3:::bt-test-lambda-responses"
  code_bundle_s3_bucket_arn             = "arn:aws:s3:::bt-test-code-bundles"
  locks_s3_path                         = "/brainstore/locks"
  brainstore_iam_role_name              = "bt-test-brainstore"
  brainstore_iam_role_arn               = "arn:aws:iam::123456789012:role/bt-test-brainstore"
  database_url_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-url"
  database_url_secret_version_id        = "99999999-8888-7777-6666-555555555555"
  redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
  redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  function_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring"
  service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-token-keyring"
  license_key_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  license_key_secret_version            = "11111111-2222-3333-4444-555555555555"
  version_tag                           = "v2.24.0"
  lambda_security_group_id              = "sg-api"
  api_role_name                         = "bt-test-APIHandlerRole"
  database_migration_id                 = "migration-1"
  postgres_username                     = "postgres"
  postgres_password                     = "secret"
  postgres_host                         = "db.internal"
  postgres_port                         = 5432
  service_token_secret_key              = "service-token"
}

run "sync_input_carries_the_base_revisions" {
  command = apply
  module {
    source = "./modules/brainstore-pools"
  }

  override_resource {
    target = aws_lambda_invocation.pool_sync_rollout
    values = { result = "{\"synced_pools\":[],\"skipped_pools\":[],\"pending_pools\":[\"pool-a\"]}" }
  }

  assert {
    condition = (
      jsondecode(aws_lambda_invocation.pool_sync_rollout.input).baseTaskDefinitions == {
        s  = "bt-test-dedicated-pools-brainstore-reader-s:3"
        m  = "bt-test-dedicated-pools-brainstore-reader-m:3"
        l  = "bt-test-dedicated-pools-brainstore-reader-l:3"
        xl = "bt-test-dedicated-pools-brainstore-reader-xl:3"
      }
      && aws_lambda_invocation.pool_sync_retry.input == aws_lambda_invocation.pool_sync_rollout.input
      && jsondecode(aws_lambda_invocation.pool_sync_retry.input).returnOnTimeout
    )
    error_message = "Both sync invocations must carry the base revisions so a new revision reruns them, and the retry must set returnOnTimeout so it waits for pending pools instead of skipping them."
  }

  assert {
    condition     = aws_lambda_invocation.pool_sync_rollout.triggers.function_version == aws_lambda_function.pool_sync.s3_key
    error_message = "A new pool sync bundle must rerun the sync, even when the base revisions are unchanged."
  }

  assert {
    condition     = output.sync_completion_id == aws_lambda_invocation.pool_sync_retry.id
    error_message = "A rollout still pending after the first invocation must release the gate once the retry finishes."
  }

  assert {
    condition     = output.api_env_vars["BRAINSTORE_ECS_BASE_TASK_DEFINITIONS"] == "l=bt-test-dedicated-pools-brainstore-reader-l:3,m=bt-test-dedicated-pools-brainstore-reader-m:3,s=bt-test-dedicated-pools-brainstore-reader-s:3,xl=bt-test-dedicated-pools-brainstore-reader-xl:3"
    error_message = "BRAINSTORE_ECS_BASE_TASK_DEFINITIONS must list the exact base revisions as <size>=<family>:<revision>."
  }
}

run "retry_rejects_pending_pools" {
  command = apply
  module {
    source = "./modules/brainstore-pools"
  }

  variables {
    deployment_name = "bt-pending"
  }

  override_resource {
    target = aws_lambda_invocation.pool_sync_retry
    values = { result = "{\"synced_pools\":[],\"skipped_pools\":[],\"pending_pools\":[\"pool-a\"]}" }
  }

  expect_failures = [
    aws_lambda_invocation.pool_sync_retry,
  ]
}

run "api_pool_permissions_are_scoped_to_the_pools_cluster" {
  command = apply
  module {
    source = "./modules/brainstore-pools"
  }

  assert {
    condition     = aws_iam_role_policy.api_pool_management.role == "bt-test-APIHandlerRole"
    error_message = "Pool management permissions must go on the ECS API role."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.api_pool_management.policy).Statement :
      statement.Resource if statement.Sid == "AllowManagePoolServices"
    ]) == "arn:aws:ecs:us-east-1:123456789012:service/bt-test-dedicated-pools/brainstore-reader-*"
    error_message = "The API may only manage pool services in the pools cluster."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.api_pool_management.policy).Statement :
      statement.Resource if statement.Sid == "AllowManagePoolTargetGroups"
    ]) == "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bstr-*/*"
    error_message = "The API may only manage bstr-* target groups."
  }

  assert {
    condition = (
      output.api_env_vars["USE_ECS_BRAINSTORE_FOR_READERS"] == "true"
      && output.api_env_vars["BRAINSTORE_ECS_CLUSTER_NAME"] == "bt-test-dedicated-pools"
      && !contains(keys(output.api_env_vars), "BRAINSTORE_ECS_READER_URL")
      && !contains(keys(output.api_env_vars), "BRAINSTORE_ECS_READER_LISTENER_ARN")
      && !contains(keys(output.api_env_vars), "BRAINSTORE_BENCHMARK_RUNNER_IMAGE")
    )
    error_message = "The ECS API must route pool queries to pools and set no reader ALB variables."
  }

  assert {
    condition = (
      !contains(keys(aws_lambda_function.pool_cron.environment[0].variables), "BRAINSTORE_BENCHMARK_RUNNER_IMAGE")
      && alltrue([
        for statement in jsondecode(aws_iam_role_policy.pool_cron.policy).Statement :
        !contains(flatten([statement.Action]), "ecs:UpdateService")
      ])
    )
    error_message = "The pool cron must leave benchmark expiry disabled without a runner image."
  }
}

run "benchmark_runner_wires_the_sidecar_and_expiry" {
  command = apply
  module {
    source = "./modules/brainstore-pools"
  }

  variables {
    benchmark_runner_image = "123456789012.dkr.ecr.us-east-1.amazonaws.com/benchmark-runner@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  }

  assert {
    condition = alltrue([
      for task_definition in aws_ecs_task_definition.brainstore_reader :
      task_definition.network_mode == "bridge"
      && contains(jsondecode(task_definition.container_definitions)[0].environment, {
        name  = "BRAINSTORE_DISABLE_STATUS_UPDATES"
        value = "true"
      })
    ])
    error_message = "Benchmark readers must support ECS links and leave index operation status alone."
  }

  assert {
    condition = (
      output.api_env_vars["BRAINSTORE_BENCHMARK_RUNNER_IMAGE"] == var.benchmark_runner_image
      && aws_lambda_function.pool_cron.environment[0].variables["BRAINSTORE_BENCHMARK_RUNNER_IMAGE"] == var.benchmark_runner_image
    )
    error_message = "The ECS API and the pool cron must use the configured benchmark runner image."
  }

  assert {
    condition = {
      for statement in jsondecode(aws_iam_role_policy.pool_cron.policy).Statement :
      statement.Action => statement.Resource
      if contains([
        "AllowReleaseExpiredBenchmarkPools",
        "AllowReadBenchmarkRunTaskDefinitions",
        "AllowDescribeSharedReaderService",
      ], statement.Sid)
      } == {
      "ecs:UpdateService"          = "arn:aws:ecs:us-east-1:123456789012:service/bt-test-dedicated-pools/brainstore-reader-*"
      "ecs:DescribeTaskDefinition" = "*"
      "ecs:DescribeServices"       = "arn:aws:ecs:us-east-1:123456789012:service/bt-test-dedicated-pools/brainstore-reader"
    }
    error_message = "The cron must read the run descriptor and scale down expired services in the pool cluster."
  }
}
