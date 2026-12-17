mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  brainstore_s3_bucket_arn    = "arn:aws:s3:::bt-test-brainstore"
  deployment_name             = "bt-test"
  kms_key_arn                 = "arn:aws:kms:us-east-1:123456789012:key/test"
  task_execution_role_arn     = "arn:aws:iam::123456789012:role/bt-test-gateway-task-exec"
  task_role_arn               = "arn:aws:iam::123456789012:role/bt-test-gateway-task"
  vpc_id                      = "vpc-0123456789abcdef0"
  private_subnet_ids          = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  ecs_cluster_arn             = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
  ecs_cluster_name            = "bt-test"
  container_image             = "public.ecr.aws/braintrust/gateway:test"
  target_group_arn            = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/gateway/1234567890123456"
  alb_security_group_id       = "sg-0123456789abcdef2"
  gateway_http_listener_arn   = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/gateway/1234567890123456/1234567890123456"
  gateway_url                 = "http://gateway.internal"
  braintrust_api_url          = "http://api.internal"
  redis_url_secret_arn        = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
  redis_url_secret_version_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  redis_port                  = 6379
  redis_security_group_id     = "sg-0123456789abcdef1"
}

run "gateway_waits_for_healthy_deployment" {
  command = plan
  module {
    source = "./modules/gateway-ecs"
  }

  assert {
    condition = (
      aws_ecs_service.gateway.wait_for_steady_state &&
      aws_ecs_service.gateway.deployment_circuit_breaker[0].enable &&
      aws_ecs_service.gateway.desired_count >= 1
    )
    error_message = "The readiness gate requires a nonempty stable ECS service with deployment failure detection."
  }

  assert {
    condition = one([
      for env in jsondecode(aws_ecs_task_definition.gateway.container_definitions)[0].environment : env.value
      if env.name == "OVERRIDE_BRAINTRUST_API_URL"
    ]) == "http://api.internal"
    error_message = "Gateway API calls must use the supplied private API address."
  }


  assert {
    condition = tonumber(one([
      for env in jsondecode(aws_ecs_task_definition.gateway.container_definitions)[0].environment : env.value
      if env.name == "GATEWAY_KEEP_ALIVE_SECONDS"
    ])) == var.alb_idle_timeout + 60
    error_message = "Gateway keep-alive must be 60 seconds longer than the configured ALB idle timeout."
  }
  assert {
    condition = tonumber(one([
      for env in jsondecode(aws_ecs_task_definition.gateway.container_definitions)[0].environment : env.value
      if env.name == "GATEWAY_KEEP_ALIVE_SECONDS"
    ])) == var.alb_idle_timeout + 60
    error_message = "Gateway keep-alive must be 60 seconds longer than the configured ALB idle timeout."
  }

  assert {
    condition = alltrue([
      for env in jsondecode(aws_ecs_task_definition.gateway.container_definitions)[0].environment :
      env.name != "BRAINTRUST_API_URL"
    ])
    error_message = "The gateway must use OVERRIDE_BRAINTRUST_API_URL instead of BRAINTRUST_API_URL."
  }

  assert {
    condition     = output.gateway_url == "http://gateway.internal"
    error_message = "The readiness output must preserve the gateway endpoint."
  }

  variables {
    usage_signing_key                 = { arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001" }
    brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    alb_idle_timeout                  = 3900
  }
}

run "explicit_keep_alive_override_wins" {
  command = plan
  module {
    source = "./modules/gateway-ecs"
  }

  assert {
    condition = one([
      for env in jsondecode(aws_ecs_task_definition.gateway.container_definitions)[0].environment : env.value
      if env.name == "GATEWAY_KEEP_ALIVE_SECONDS"
    ]) == "4200"
    error_message = "An explicit GATEWAY_KEEP_ALIVE_SECONDS extra env var must override the derived default."
  }

  variables {
    usage_signing_key                 = { arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001" }
    brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    alb_idle_timeout                  = 3900
    extra_env_vars = {
      GATEWAY_KEEP_ALIVE_SECONDS = "4200"
    }
  }
}

