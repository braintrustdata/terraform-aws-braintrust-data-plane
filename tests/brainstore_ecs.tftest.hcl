mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name                       = "bt-test"
  fleet_name                            = "burst"
  role                                  = "reader"
  kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
  vpc_id                                = "vpc-11111111111111111"
  private_subnet_ids                    = ["subnet-11111111111111111", "subnet-22222222222222222", "subnet-33333333333333333"]
  brainstore_instance_security_group_id = "sg-brainstore"
  authorized_security_groups            = { "API" = "sg-api" }
  instance_type                         = "m7gd.4xlarge"
  min_count                             = 2
  max_count                             = 10
  brainstore_version                    = "v2.25.0"
  braintrust_api_url                    = "http://api.internal"
  monitoring_telemetry                  = "status,metrics"
  brainstore_s3_bucket_arn              = "arn:aws:s3:::bt-test-brainstore"
  lambda_responses_s3_bucket_arn        = "arn:aws:s3:::bt-test-lambda-responses"
  code_bundle_s3_bucket_arn             = "arn:aws:s3:::bt-test-code-bundles"
  locks_s3_path                         = "/brainstore/locks"
  database_url_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-url"
  redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
  redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-token"
  license_key_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  license_key_secret_version            = "11111111-2222-3333-4444-555555555555"
  extra_env_vars                        = { BRAINSTORE_MAX_SEGMENTS_FOR_SEARCH = "25000" }
  extra_secrets = [
    { name = "LAUNCHDARKLY_SDK_KEY", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:launchdarkly-AbCdEf" },
  ]
}

run "reader_fleet" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  assert {
    condition = (
      aws_ecs_cluster.this.name == "bt-test-brainstore-burst" &&
      aws_ecs_service.brainstore.name == "brainstore-burst-reader" &&
      aws_lb.brainstore.name == "bt-test-bs-burst" &&
      aws_ecs_service.brainstore.tags["BrainstoreRole"] == "BurstReader"
    )
    error_message = "The fleet must be named after the deployment and fleet, and tagged BurstReader."
  }

  assert {
    condition = (
      aws_ecs_cluster_capacity_providers.this.capacity_providers == toset([aws_ecs_capacity_provider.host.name]) &&
      aws_autoscaling_group.host.max_size == 20 &&
      aws_ecs_service.brainstore.deployment_maximum_percent == 200 &&
      aws_ecs_service.brainstore.deployment_minimum_healthy_percent == 100
    )
    error_message = "The fleet must own its cluster's capacity provider and have hosts for a 200% rolling deployment."
  }

  assert {
    condition = (
      aws_launch_template.host.metadata_options[0].http_put_response_hop_limit == 1 &&
      aws_autoscaling_group.host.force_delete
    )
    error_message = "Bridge-mode containers must not reach IMDS, and the ASG must delete despite scale-in protection."
  }

  assert {
    condition = (
      aws_lb.brainstore.internal &&
      aws_lb.brainstore.load_balancer_type == "application" &&
      aws_lb_target_group.brainstore.load_balancing_algorithm_type == "least_outstanding_requests" &&
      aws_lb_target_group.brainstore.deregistration_delay == "35"
    )
    error_message = "The fleet must sit behind an internal ALB with least outstanding requests and a 35s drain."
  }

  assert {
    condition = (
      jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].memoryReservation == 114688 &&
      { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_OBJECT_STORE_CACHE_FILE_SIZE"] == "855gb"
    )
    error_message = "Memory and cache size must derive from the instance type."
  }

  assert {
    condition = (
      contains([for s in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].secrets : s.name], "LAUNCHDARKLY_SDK_KEY") &&
      !contains([for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name], "LAUNCHDARKLY_SDK_KEY") &&
      strcontains(aws_iam_role_policy.task_execution_secrets.policy, "secret:launchdarkly-AbCdEf")
    )
    error_message = "Extra secrets must be injected as ECS secrets that the execution role can read."
  }

  assert {
    condition = (
      length(aws_ecs_service.datadog_agent) == 0 &&
      !contains([for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name], "BRAINSTORE_OTLP_HTTP_ENDPOINT")
    )
    error_message = "Without internal observability, there must be no Datadog agent or OTLP endpoint."
  }
}

run "datadog_agent_daemon" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    monitoring_telemetry                          = "status"
    internal_observability_enabled                = true
    internal_observability_api_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
    internal_observability_api_key_secret_version = "99999999-2222-3333-4444-555555555555"
    internal_observability_env_name               = "test"
  }

  assert {
    condition = (
      aws_ecs_service.datadog_agent[0].scheduling_strategy == "DAEMON" &&
      aws_ecs_task_definition.datadog_agent[0].network_mode == "host" &&
      jsondecode(aws_ecs_task_definition.datadog_agent[0].container_definitions)[0].secrets[0].name == "DD_API_KEY"
    )
    error_message = "Internal observability must run the Datadog agent daemon with its API key as a secret."
  }

  assert {
    condition     = { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_OTLP_HTTP_ENDPOINT"] == "http://172.17.0.1:4318"
    error_message = "Bridge-mode readers must send OTLP to the host's Datadog agent."
  }
}

run "rejects_secret_in_extra_env_vars" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    extra_env_vars = { LAUNCHDARKLY_SDK_KEY = "sdk-key" }
  }

  expect_failures = [
    var.extra_env_vars,
  ]
}

run "rejects_ca_bundle_in_extra_env_vars" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    extra_env_vars = { BRAINTRUST_CUSTOM_CA_BUNDLE = "pem" }
  }

  expect_failures = [
    var.extra_env_vars,
  ]
}
