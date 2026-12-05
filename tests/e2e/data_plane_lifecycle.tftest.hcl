# Applies a default data plane to AWS Emulator, then destroys it.
#
# Run with scripts/aws-emulator-e2e-test. It starts the emulator and points the
# AWS provider at it. terraform test destroys the run's resources when the file
# finishes and fails if the destroy fails.

provider "aws" {
  region = "us-east-1"

  # With an account ID, the provider reads S3 bucket tags through S3 Control,
  # which puts the account ID in the endpoint host name
  # (000000000000.127.0.0.1). That host does not resolve. Without an account
  # ID, the provider uses GetBucketTagging on the S3 endpoint. Credential
  # validation also looks up the account ID, so skip it too.
  # scripts/aws-emulator-e2e-test checks that the credentials reach the
  # emulator before Terraform runs.
  skip_credentials_validation = true
  skip_requesting_account_id  = true
}

# The emulator's image catalog has no Canonical Ubuntu images. Use its
# al2023-ami-2023.8.20251104.0-kernel-6.18-arm64 image instead. The ID is
# stable for the pinned emulator version.
override_data {
  target = module.brainstore[0].data.aws_ami.ubuntu_24_04
  values = {
    id = "ami-00000000000000055"
  }
}

# scripts/aws-emulator-e2e-test creates the Lambdas from placeholder zips.
# The emulator's runtimes cannot run the real artifacts either:
# MigrateDatabaseFunction fails to load its native psycopg2, and the
# BrainstoreDeployment Node handler cannot load node:process. The migration and
# the Brainstore rollout also need a real database and real Brainstore
# instances. Skip the invocations and report success.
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

# The emulator never starts container images, so ECS tasks fail their health
# checks and the services never reach a steady state. Skip the ECS services
# and the autoscaling resources that require them. Task definitions, load
# balancers, and everything else stay real. The provider checks that alarm
# actions are ARNs, so the step policies that alarms use get one. Keep this
# list the same in every file in tests/e2e.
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
  deployment_name        = "bt-e2e"
  braintrust_org_name    = "e2e-org"
  brainstore_license_key = "e2e-license"

  # The test must destroy the database.
  DANGER_disable_database_deletion_protection = true

  # The warmup Lambda creates functions outside Terraform state, which the
  # destroy would leave behind.
  enable_quarantine_vpc = false

  # The emulator's RDS catalog has no db.r8g classes for PostgreSQL 15.
  postgres_instance_type = "db.r7g.large"
}

run "create_data_plane" {
  command = apply

  assert {
    condition     = startswith(output.api_url, "https://")
    error_message = "The data plane must publish a CloudFront API URL."
  }

  assert {
    condition     = output.main_vpc_id != null
    error_message = "The data plane must create the main VPC."
  }
}
