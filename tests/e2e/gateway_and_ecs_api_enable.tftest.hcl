# Applies a data plane on Lambda ingress without the private AI gateway, then
# a second apply turns on the gateway and ECS ingress. terraform test destroys
# the resources when the file finishes and fails if the destroy fails.
#
# Run with scripts/aws-emulator-e2e-test. See data_plane_lifecycle.tftest.hcl
# for why the provider settings and overrides below are necessary.

provider "aws" {
  region                      = "us-east-1"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
}

override_data {
  target = module.brainstore[0].data.aws_ami.ubuntu_24_04
  values = {
    id = "ami-00000000000000055"
  }
}

override_resource {
  target = module.services[0].aws_lambda_invocation.invoke_database_migration
}

override_resource {
  target = module.brainstore_deployment[0].aws_lambda_invocation.rollout
  values = { result = "{\"status\":\"complete\"}" }
}

override_resource {
  target = module.brainstore_deployment[0].aws_lambda_invocation.retry
  values = { result = "{\"status\":\"complete\"}" }
}

override_resource {
  target = module.api_ecs[0].aws_ecs_service.braintrust_api
}
override_resource {
  target = module.api_ecs[0].aws_ecs_service.braintrust_api_ingest
}
override_resource {
  target = module.api_ecs[0].aws_ecs_service.braintrust_api_background
}
override_resource {
  target = module.gateway_ecs[0].aws_ecs_service.gateway
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_target.braintrust_api
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_target.braintrust_api_ingest
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_target.braintrust_api_background
}
override_resource {
  target = module.gateway_ecs[0].aws_appautoscaling_target.gateway
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_cpu_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_memory_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_event_loop_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_event_loop_delay_step
  values = { arn = "arn:aws:autoscaling:us-east-1:000000000000:scalingPolicy:00000000-0000-0000-0000-000000000000:resource/ecs/service/e2e/e2e:policyName/event-loop-delay-step" }
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_ingest_cpu_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_ingest_memory_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_ingest_event_loop_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_ingest_event_loop_delay_step
  values = { arn = "arn:aws:autoscaling:us-east-1:000000000000:scalingPolicy:00000000-0000-0000-0000-000000000000:resource/ecs/service/e2e/e2e:policyName/event-loop-delay-step" }
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_background_cpu_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_background_memory_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_background_event_loop_target
}
override_resource {
  target = module.api_ecs[0].aws_appautoscaling_policy.braintrust_api_background_event_loop_delay_step
  values = { arn = "arn:aws:autoscaling:us-east-1:000000000000:scalingPolicy:00000000-0000-0000-0000-000000000000:resource/ecs/service/e2e/e2e:policyName/event-loop-delay-step" }
}
override_resource {
  target = module.gateway_ecs[0].aws_appautoscaling_policy.gateway_cpu_target
}
override_resource {
  target = module.gateway_ecs[0].aws_appautoscaling_policy.gateway_memory_target
}

variables {
  deployment_name        = "bt-e2e-flags"
  braintrust_org_name    = "e2e-org"
  brainstore_license_key = "e2e-license"

  DANGER_disable_database_deletion_protection = true
  enable_quarantine_vpc                       = false
  postgres_instance_type                      = "db.r7g.large"
}

run "create_lambda_ingress_without_gateway" {
  command = apply

  variables {
    create_ai_gateway = false
    # enable_ai_gateway and use_private_ai_gateway_origin require
    # create_ai_gateway.
    enable_ai_gateway             = false
    use_private_ai_gateway_origin = false
    enable_ecs_api                = false
  }

  assert {
    condition     = length(module.gateway_ecs) == 0 && length(module.gateway_alb) == 0
    error_message = "create_ai_gateway = false must not create the gateway."
  }

  assert {
    condition     = module.services[0].api_handler_arn != null && module.ingress[0].api_gateway_name != null
    error_message = "enable_ecs_api = false must serve the API from APIHandler behind API Gateway."
  }
}

run "enable_gateway_and_ecs_api" {
  command = apply

  variables {
    create_ai_gateway             = true
    enable_ai_gateway             = true
    use_private_ai_gateway_origin = true
    enable_ecs_api                = true
  }

  assert {
    condition     = length(module.gateway_ecs) == 1 && length(module.gateway_alb) == 1
    error_message = "create_ai_gateway = true must create the gateway."
  }

  assert {
    condition     = module.services[0].api_handler_arn == null && module.ingress[0].api_gateway_name == null
    error_message = "enable_ecs_api = true must remove APIHandler and API Gateway."
  }
}
