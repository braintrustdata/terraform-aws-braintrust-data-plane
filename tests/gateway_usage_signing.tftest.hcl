# Check the environment delivered to the Gateway application container.
mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name                       = "bt-test"
  kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/test"
  task_execution_role_arn               = "arn:aws:iam::123456789012:role/bt-test-gateway-task-exec"
  task_role_arn                         = "arn:aws:iam::123456789012:role/bt-test-gateway-task"
  vpc_id                                = "vpc-0123456789abcdef0"
  private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  ecs_cluster_arn                       = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
  ecs_cluster_name                      = "bt-test"
  container_image                       = "public.ecr.aws/braintrust/gateway:v2.22.0"
  target_group_arn                      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/gateway/1234567890123456"
  alb_security_group_id                 = "sg-0123456789abcdef2"
  gateway_http_listener_arn             = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/gateway/1234567890123456/1234567890123456"
  gateway_url                           = "http://gateway.internal"
  redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
  redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  redis_port                            = 6379
  redis_security_group_id               = "sg-0123456789abcdef1"
  brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
}

run "gateway_requires_usage_signing" {
  command = plan
  module { source = "./modules/gateway-ecs" }

  variables {
    usage_signing_key = { arn = "" }
  }

  expect_failures = [var.usage_signing_key]
}

run "signed_usage_uses_the_private_callback_and_scoped_key" {
  command = plan
  module { source = "./modules/gateway-ecs" }

  variables {
    braintrust_api_url = "http://api.internal"
    usage_signing_key = {
      arn = "arn:aws:kms:us-east-1:123456789012:key/usage-signer"
    }
  }

  assert {
    condition = alltrue([
      for name, value in {
        GATEWAY_USAGE_SIGNING_KEY_ARN       = var.usage_signing_key.arn
        GATEWAY_USAGE_LOCAL_SIGNING_KEY_ARN = var.usage_signing_key.arn
        GATEWAY_USAGE_HOSTED_API_URLS       = var.braintrust_api_url
        OVERRIDE_BRAINTRUST_API_URL         = var.braintrust_api_url
      } :
      one([for container in jsondecode(aws_ecs_task_definition.gateway.container_definitions) :
        one([for env in container.environment : env.value if env.name == name])
        if container.name == "gateway"
      ]) == value
    ])
    error_message = "Signed usage must target the same private API as Gateway callbacks."
  }

}

run "empty_overrides_do_not_disable_signing" {
  command = plan
  module { source = "./modules/gateway-ecs" }

  variables {
    usage_signing_key = { arn = "managed" }
    extra_env_vars = {
      GATEWAY_USAGE_SIGNING_KEY_ARN       = ""
      GATEWAY_USAGE_LOCAL_SIGNING_KEY_ARN = " "
    }
  }

  assert {
    condition = (
      local.merged_env_vars.GATEWAY_USAGE_SIGNING_KEY_ARN == "managed" &&
      local.merged_env_vars.GATEWAY_USAGE_LOCAL_SIGNING_KEY_ARN == "managed"
    )
    error_message = "Empty values must not shadow the automatic key."
  }
}

run "keeps_signing_configuration_from_environment_and_secrets" {
  command = plan
  module { source = "./modules/gateway-ecs" }

  variables {
    extra_env_vars = { GATEWAY_USAGE_SIGNING_KEY_ARN = "existing-aws-key" }
    extra_secrets = [{
      name      = "GATEWAY_USAGE_LOCAL_SIGNING_KEY_ARN"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-signer"
    }]
  }

  assert {
    condition = alltrue([
      for container in jsondecode(aws_ecs_task_definition.gateway.container_definitions) : (
        one([for env in container.environment : env.value if env.name == "GATEWAY_USAGE_SIGNING_KEY_ARN"]) == "existing-aws-key"
        && contains(container.secrets, var.extra_secrets[0])
      ) if container.name == "gateway"
    ])
    error_message = "Legacy runtime signer settings must continue to reach the Gateway."
  }
}

run "signed_usage_respects_an_explicit_callback_override" {
  command = plan
  module { source = "./modules/gateway-ecs" }

  variables {
    braintrust_api_url = "http://api.internal"
    usage_signing_key = {
      arn = "arn:aws:kms:us-east-1:123456789012:key/usage-signer"
    }
    extra_env_vars = {
      OVERRIDE_BRAINTRUST_API_URL = "http://override.internal"
    }
  }

  assert {
    condition = one([
      for container in jsondecode(aws_ecs_task_definition.gateway.container_definitions) :
      one([for env in container.environment : env.value if env.name == "GATEWAY_USAGE_HOSTED_API_URLS"])
      if container.name == "gateway"
    ]) == var.extra_env_vars.OVERRIDE_BRAINTRUST_API_URL
    error_message = "The usage destination must follow an explicit API callback override."
  }
}
