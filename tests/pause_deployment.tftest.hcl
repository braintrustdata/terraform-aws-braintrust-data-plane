# scripts/check-pause-deployment inspects the nested resources across these runs.
mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_resource "aws_appautoscaling_policy" {
    defaults = { arn = "arn:aws:autoscaling:us-east-1:872608195481:scalingPolicy:00000000-0000-0000-0000-000000000000:resource/ecs/service/mock:policyName/mock" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-east-1:872608195481:rule/mock" }
  }
  mock_resource "aws_elasticache_cluster" {
    defaults = { cache_nodes = [{ id = "0001", address = "mock.cache.internal", port = 6379, availability_zone = "us-east-1a" }] }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::872608195481:instance-profile/mock" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::872608195481:policy/mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::872608195481:role/mock" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-1:872608195481:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      arn        = "arn:aws:lambda:us-east-1:872608195481:function:mock"
      invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:872608195481:function:mock/invocations"
    }
  }
  mock_resource "aws_lambda_invocation" {
    defaults = { result = "{\"status\":\"complete\"}" }
  }
  mock_resource "aws_lambda_layer_version" {
    defaults = { arn = "arn:aws:lambda:us-east-1:872608195481:layer:mock:1" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:872608195481:loadbalancer/net/mock/8726081954813456" }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:872608195481:listener/app/mock/8726081954813456/8726081954813456" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:872608195481:targetgroup/mock/8726081954813456" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock-bucket" }
  }
}
mock_provider "random" {}
mock_provider "http" { source = "./tests/mocks/http" }

variables {
  braintrust_org_name                         = "test-org"
  primary_org_name                            = "test-org"
  deployment_name                             = "bt-test"
  ai_gateway_min_capacity                     = 4
  braintrust_api_max_count                    = 23
  brainstore_license_key                      = "test-license"
  brainstore_fast_reader_instance_count       = 1
  brainstore_automation_writer_instance_count = 1
  enable_quarantine_pruner                    = true
  enable_quarantine_vpc                       = true
}

run "create_paused" {
  command = plan
  variables { pause_deployment = true }
}

run "running" {
  command = apply
}
run "pause" {
  command = apply
  variables { pause_deployment = true }
  assert {
    condition     = module.services[0].database_migration_id == "not-invoked"
    error_message = "Pausing must suppress migration."
  }
}
run "still_paused" {
  command = plan
  variables { pause_deployment = true }
}
run "resume" {
  command = apply
}

run "resume_with_jobs_disabled" {
  command = plan
  variables {
    invoke_database_migrations = false
    enable_scheduled_jobs      = false
  }
}

run "reject_dedicated_compute" {
  command = plan
  variables {
    pause_deployment                    = true
    enable_brainstore_dedicated_compute = true
  }
  expect_failures = [var.pause_deployment]
}

run "reject_external_eks" {
  command = plan
  variables {
    pause_deployment                 = true
    use_deployment_mode_external_eks = true
    enable_eks_pod_identity          = true
    enable_quarantine_pruner         = false
  }
  expect_failures = [var.pause_deployment]
}

run "reject_burst_readers" {
  command = plan
  variables {
    pause_deployment                = true
    enable_brainstore_burst_readers = true
  }
  expect_failures = [var.pause_deployment]
}

run "reject_loop" {
  command = plan
  variables {
    pause_deployment                   = true
    enable_loop_runtime                = true
    create_loop_runtime_sandbox_ca_key = true
    create_sandbox_service             = false
    enable_sandbox_service             = false
    create_loop_runtime_microvm        = true
  }
  expect_failures = [var.pause_deployment]
}
