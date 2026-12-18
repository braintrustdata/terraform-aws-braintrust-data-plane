# ARN-only ECS extra_secrets. Consumer secrets are valueFrom references.
# The license secret stays on its own input.

mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_secretsmanager_secret_versions" {
    defaults = {
      versions = [
        { version_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", version_stages = ["AWSCURRENT"] },
        { version_id = "ffffffff-bbbb-cccc-dddd-eeeeeeeeeeee", version_stages = ["AWSPREVIOUS"] },
      ]
    }
  }
}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

run "gateway_ecs_extra_secret" {
  command = plan

  module {
    source = "./modules/gateway-ecs"
  }

  variables {
    deployment_name                           = "bt-test"
    kms_key_arn                               = "arn:aws:kms:us-east-1:123456789012:key/test"
    task_execution_role_arn                   = "arn:aws:iam::123456789012:role/bt-test-gateway-task-exec"
    task_role_arn                             = "arn:aws:iam::123456789012:role/bt-test-gateway-task"
    vpc_id                                    = "vpc-0123456789abcdef0"
    private_subnet_ids                        = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    ecs_cluster_arn                           = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                          = "bt-test"
    container_image                           = "123456789012.dkr.ecr.us-east-1.amazonaws.com/gateway:test"
    target_group_arn                          = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/gateway/1234567890123456"
    alb_security_group_id                     = "sg-0123456789abcdef2"
    gateway_http_listener_arn                 = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/gateway/1234567890123456/1234567890123456"
    gateway_url                               = "http://gateway.internal"
    redis_url_secret_arn                      = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id               = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    redis_port                                = 6379
    redis_security_group_id                   = "sg-0123456789abcdef1"
    internal_observability_enabled            = true
    internal_observability_api_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
    internal_observability_env_name           = "test"
    brainstore_license_key_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_license_key_secret_version     = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    extra_env_vars = {
      NATIVE_INFERENCE_ENVIRONMENT = "eu"
    }
    extra_secrets = [
      {
        name      = "NATIVE_INFERENCE_SECRET_KEY"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:native-inference-AbCdEf"
      }
    ]
  }

  assert {
    condition     = one([for c in jsondecode(aws_ecs_task_definition.gateway.container_definitions) : one([for secret in c.secrets : secret.valueFrom if secret.name == "NATIVE_INFERENCE_SECRET_KEY"]) if c.name == "gateway"]) == "arn:aws:secretsmanager:us-east-1:123456789012:secret:native-inference-AbCdEf" && one([for c in jsondecode(aws_ecs_task_definition.gateway.container_definitions) : one([for secret in c.secrets : secret.valueFrom if secret.name == "BRAINSTORE_LICENSE_KEY"]) if c.name == "gateway"]) == "arn:aws:secretsmanager:us-east-1:123456789012:secret:license:::aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    error_message = "Gateway extra secrets must be injected beside the license secret."
  }
}

run "root_wires_extra_secrets" {
  command = plan

  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    ai_gateway_extra_secrets = [
      {
        name      = "NATIVE_INFERENCE_SECRET_KEY"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:native-inference-AbCdEf"
      }
    ]
    braintrust_api_extra_secrets = [
      {
        name      = "LAUNCHDARKLY_SDK_KEY"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:launchdarkly-XyZ123:::01234567-89ab-cdef-0123-456789abcdef"
      }
    ]
  }
}

run "extra_env_denylist_rejects_secret_key" {
  command = plan

  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    ai_gateway_extra_env_vars = {
      NATIVE_INFERENCE_SECRET_KEY = "should-fail-validation"
    }
  }

  expect_failures = [
    var.ai_gateway_extra_env_vars,
  ]
}

run "root_rejects_secret_in_api_service_env" {
  command = plan

  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    service_extra_env_vars = {
      CatchupETL               = {}
      BillingCron              = {}
      MigrateDatabaseFunction  = {}
      QuarantineWarmupFunction = {}
      AutomationCron           = {}
      braintrust-api-ingest    = { PG_URL = "should-fail-validation" }
    }
  }

  expect_failures = [var.service_extra_env_vars]
}

run "extra_secrets_rejects_owned_name" {
  command = plan

  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    braintrust_api_extra_secrets = [
      {
        name      = "PG_URL"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-AbCdEf"
      }
    ]
  }

  expect_failures = [
    var.braintrust_api_extra_secrets,
  ]
}

run "extra_secrets_rejects_non_arn" {
  command = plan

  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    ai_gateway_extra_secrets = [
      {
        name      = "NATIVE_INFERENCE_SECRET_KEY"
        valueFrom = "not-an-arn"
      }
    ]
  }

  expect_failures = [
    var.ai_gateway_extra_secrets,
  ]
}

run "brainstore_rejects_both_version_stage_and_id" {
  command = plan

  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    brainstore_extra_secrets = [{
      name      = "EXAMPLE_TOKEN"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf::AWSPREVIOUS:01234567-89ab-cdef-0123-456789abcdef"
    }]
  }

  expect_failures = [var.brainstore_extra_secrets]
}
