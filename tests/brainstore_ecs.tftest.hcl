mock_provider "aws" {
  source = "./tests/mocks/aws"

  # Valid ARNs for the network_access apply run.
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/bt-test-brainstore-burst" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/bt-test-brainstore-burst" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/bt-test-bs-burst/1234567890123456" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-bs-burst/1234567890123456" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }
  mock_resource "aws_autoscaling_group" {
    defaults = { arn = "arn:aws:autoscaling:us-east-1:123456789012:autoScalingGroup:11111111-1111-1111-1111-111111111111:autoScalingGroupName/bt-test-brainstore-burst" }
  }
}

variables {
  deployment_name                       = "bt-test"
  fleet_name                            = "burst"
  role                                  = "reader"
  kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
  brainstore_iam_role_name              = "bt-test-brainstore-ec2-role"
  brainstore_iam_role_arn               = "arn:aws:iam::123456789012:role/bt-test-brainstore-ec2-role"
  ecs_cluster_name                      = "bt-test"
  ecs_cluster_arn                       = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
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
  database_url_secret_version_id        = "dddddddd-bbbb-cccc-dddd-eeeeeeeeeeee"
  redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
  redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  function_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keys"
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
      aws_ecs_capacity_provider.host.name == "bt-test-brainstore-burst" &&
      aws_ecs_service.brainstore.name == "brainstore-burst-reader" &&
      aws_lb.brainstore.name == "bt-test-bs-burst" &&
      aws_ecs_service.brainstore.tags["BrainstoreRole"] == "BurstReader" &&
      aws_lb.brainstore.tags["BrainstoreRole"] == "BurstReader" &&
      one([for t in aws_autoscaling_group.host.tag : t.value if t.key == "BrainstoreRole"]) == "BurstReader" &&
      one([for s in aws_launch_template.host.tag_specifications : s.tags["BrainstoreRole"] if s.resource_type == "instance"]) == "BurstReader"
    )
    error_message = "The fleet must be named after the deployment and fleet, and tagged BurstReader."
  }

  assert {
    condition     = !contains([for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name], "BRAINSTORE_QUERY_LOG_THRESHOLD_SECONDS")
    error_message = "A reader fleet must not get the fast reader environment."
  }

  assert {
    condition = (
      aws_ecs_service.brainstore.cluster == var.ecs_cluster_arn &&
      one(aws_ecs_service.brainstore.capacity_provider_strategy).capacity_provider == aws_ecs_capacity_provider.host.name &&
      output.capacity_provider_name == aws_ecs_capacity_provider.host.name &&
      aws_appautoscaling_target.brainstore.resource_id == "service/bt-test/brainstore-burst-reader"
    )
    error_message = "The fleet must run in the supplied cluster on its own capacity provider, and export the provider for the cluster association."
  }

  assert {
    condition = (
      aws_autoscaling_group.host.max_size == 20 &&
      aws_ecs_service.brainstore.deployment_maximum_percent == 200 &&
      aws_ecs_service.brainstore.deployment_minimum_healthy_percent == 100
    )
    error_message = "The fleet must have hosts for a 200% rolling deployment."
  }

  assert {
    condition = (
      aws_launch_template.host.metadata_options[0].http_put_response_hop_limit == 1 &&
      aws_ecs_task_definition.brainstore.network_mode == "host" &&
      aws_autoscaling_group.host.force_delete
    )
    error_message = "Only host-network containers may reach IMDS, Brainstore must be one, and the ASG must delete despite scale-in protection."
  }

  assert {
    condition = (
      aws_autoscaling_group.host.instance_refresh[0].strategy == "Rolling" &&
      aws_autoscaling_group.host.instance_refresh[0].preferences[0].min_healthy_percentage == 100 &&
      aws_autoscaling_group.host.instance_refresh[0].preferences[0].scale_in_protected_instances == "Refresh"
    )
    error_message = "A new launch template must roll the scale-in protected hosts without losing capacity."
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
      { for s in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].secrets : s.name => s.valueFrom }["FUNCTION_SECRET_KEY"] == var.function_secret_arn &&
      strcontains(aws_iam_role_policy.task_execution_secrets.policy, var.function_secret_arn)
    )
    error_message = "Readers must get FUNCTION_SECRET_KEY, like the Brainstore EC2 readers."
  }

  assert {
    condition = alltrue([
      for name in ["BRAINSTORE_METADATA_URI", "BRAINSTORE_WAL_URI"] :
      { for s in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].secrets : s.name => s.valueFrom }[name] == "${var.database_url_secret_arn}:::${var.database_url_secret_version_id}"
    ])
    error_message = "The Postgres URL secrets must pin the secret version, so tasks wait for the value."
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
    ecs_backlog_namespace                         = "Braintrust/bt-test/ECSReaders"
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
    condition = (
      aws_ecs_service.datadog_agent[0].name == "datadog-agent-burst" &&
      aws_ecs_service.datadog_agent[0].cluster == var.ecs_cluster_arn &&
      one(aws_ecs_service.datadog_agent[0].placement_constraints).type == "memberOf" &&
      one(aws_ecs_service.datadog_agent[0].placement_constraints).expression == "attribute:brainstore-fleet == burst"
    )
    error_message = "In the shared cluster, the Datadog agent daemon must run only on the fleet's hosts."
  }

  assert {
    condition = (
      aws_ecs_task_definition.brainstore.network_mode == "host" &&
      { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_STATSD_ENDPOINT"] == "127.0.0.1:8135" &&
      { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_OTLP_HTTP_ENDPOINT"] == "http://localhost:4318" &&
      { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_OTLP_TELEMETRY"] == "metrics"
    )
    error_message = "Readers must send metrics to Datadog and backlog to the host CloudWatch agent."
  }

  assert {
    condition = (
      jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].memoryReservation == 114176 &&
      jsondecode(aws_ecs_task_definition.datadog_agent[0].container_definitions)[0].memoryReservation == 512
    )
    error_message = "The Datadog agent's memory must come out of the reader's 7/8 share."
  }
}

run "rejects_host_under_8_gib" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  override_data {
    target = data.aws_ec2_instance_type.host
    values = {
      memory_size = 4096
    }
  }

  expect_failures = [
    data.aws_ec2_instance_type.host,
  ]
}

run "pulse_metrics_disable_otlp" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    monitoring_telemetry                          = "status,metrics"
    internal_observability_enabled                = true
    internal_observability_api_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
    internal_observability_api_key_secret_version = "99999999-2222-3333-4444-555555555555"
    internal_observability_env_name               = "test"
  }

  assert {
    condition     = { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_OTLP_HTTP_ENDPOINT"] == ""
    error_message = "When Pulse sends metrics, readers must not send OTLP signals the Datadog agent drops."
  }
}

run "network_access" {
  command = apply
  module {
    source = "./modules/brainstore-ecs"
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.alb_ingress_from_authorized_security_groups["API"].security_group_id == aws_security_group.alb.id &&
      aws_vpc_security_group_ingress_rule.alb_ingress_from_authorized_security_groups["API"].referenced_security_group_id == "sg-api" &&
      aws_vpc_security_group_ingress_rule.alb_ingress_from_authorized_security_groups["API"].from_port == 4000 &&
      aws_vpc_security_group_egress_rule.alb_egress_to_hosts.referenced_security_group_id == aws_security_group.host.id &&
      aws_vpc_security_group_ingress_rule.host_ingress_from_alb.security_group_id == aws_security_group.host.id &&
      aws_vpc_security_group_ingress_rule.host_ingress_from_alb.referenced_security_group_id == aws_security_group.alb.id &&
      aws_vpc_security_group_ingress_rule.host_ingress_from_alb.from_port == 4000
    )
    error_message = "The API must reach the ALB, and the ALB must reach the hosts, on port 4000."
  }

  assert {
    condition = (
      toset(aws_launch_template.host.vpc_security_group_ids) == toset([aws_security_group.host.id, "sg-brainstore"]) &&
      aws_security_group.alb.vpc_id == var.vpc_id &&
      aws_security_group.host.vpc_id == var.vpc_id &&
      toset(aws_lb.brainstore.subnets) == toset(var.private_subnet_ids) &&
      toset(aws_autoscaling_group.host.vpc_zone_identifier) == toset(var.private_subnet_ids)
    )
    error_message = "The ALB and hosts must use the supplied VPC, private subnets, and shared Brainstore security group."
  }
}

run "awsvpc_network_mode" {
  command = apply
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    network_mode = "awsvpc"
  }

  assert {
    condition = (
      aws_ecs_task_definition.brainstore.network_mode == "awsvpc" &&
      one(aws_ecs_service.brainstore.placement_constraints).type == "distinctInstance" &&
      toset(one(aws_ecs_service.brainstore.network_configuration).security_groups) == toset([aws_security_group.task[0].id, "sg-brainstore"]) &&
      aws_lb_target_group.brainstore.target_type == "ip" &&
      aws_lb_target_group.brainstore.name == "bt-test-bi-burst"
    )
    error_message = "With awsvpc, tasks must get their own security group, be placed one per host, and register by IP."
  }

  assert {
    condition = (
      aws_vpc_security_group_egress_rule.alb_egress_to_hosts.referenced_security_group_id == aws_security_group.task[0].id &&
      aws_vpc_security_group_ingress_rule.host_ingress_from_alb.security_group_id == aws_security_group.task[0].id
    )
    error_message = "With awsvpc, the ALB must reach the task security group."
  }
}

run "awsvpc_back_to_host" {
  command = apply
  module {
    source = "./modules/brainstore-ecs"
  }

  # network_mode defaults to host.

  assert {
    condition = (
      length(aws_security_group.task) == 0 &&
      aws_ecs_task_definition.brainstore.network_mode == "host" &&
      aws_lb_target_group.brainstore.target_type == "instance" &&
      aws_vpc_security_group_egress_rule.alb_egress_to_hosts.referenced_security_group_id == aws_security_group.host.id &&
      aws_vpc_security_group_ingress_rule.host_ingress_from_alb.security_group_id == aws_security_group.host.id
    )
    error_message = "Switching back to host must drop the task security group and point the ALB rules at the host group."
  }
}

run "awsvpc_rejects_agent_otlp" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    network_mode                                  = "awsvpc"
    monitoring_telemetry                          = "status"
    internal_observability_enabled                = true
    internal_observability_api_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
    internal_observability_api_key_secret_version = "99999999-2222-3333-4444-555555555555"
    internal_observability_env_name               = "test"
  }

  expect_failures = [
    aws_ecs_task_definition.brainstore,
  ]
}

run "awsvpc_rejects_backlog_reporting" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    network_mode          = "awsvpc"
    ecs_backlog_namespace = "Braintrust/bt-test/ECSReaders"
  }

  expect_failures = [
    aws_ecs_task_definition.brainstore,
  ]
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

run "fast_reader_fleet_with_name_and_tag_overrides" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    fleet_name    = "fast"
    role          = "fast_reader"
    service_name  = "brainstore-fast-reader"
    role_tag      = "FastReaderEcs"
    host_role_tag = "FastReader"
  }

  assert {
    condition = (
      aws_ecs_service.brainstore.name == "brainstore-fast-reader" &&
      aws_appautoscaling_target.brainstore.resource_id == "service/bt-test/brainstore-fast-reader" &&
      aws_lb.brainstore.name == "bt-test-bs-fast" &&
      aws_ecs_service.brainstore.tags["BrainstoreRole"] == "FastReaderEcs" &&
      aws_lb.brainstore.tags["BrainstoreRole"] == "FastReaderEcs"
    )
    error_message = "service_name and role_tag must name and tag the service and ALB."
  }

  assert {
    condition = (
      one([for t in aws_autoscaling_group.host.tag : t.value if t.key == "BrainstoreRole"]) == "FastReader" &&
      alltrue([for s in aws_launch_template.host.tag_specifications : s.tags["BrainstoreRole"] == "FastReader"])
    )
    error_message = "host_role_tag must tag the hosts, which Brainstore reports as its role."
  }

  assert {
    condition = (
      { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_QUERY_LOG_THRESHOLD_SECONDS"] == "3" &&
      { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_READER_ONLY_MODE"] == "true"
    )
    error_message = "A fast reader fleet must get the fast reader environment of the EC2 fast readers."
  }
}

run "fast_reader_extra_env_vars_override_defaults" {
  command = plan
  module {
    source = "./modules/brainstore-ecs"
  }

  variables {
    fleet_name     = "fast"
    role           = "fast_reader"
    extra_env_vars = { BRAINSTORE_QUERY_LOG_THRESHOLD_SECONDS = "15" }
  }

  assert {
    condition     = { for e in jsondecode(aws_ecs_task_definition.brainstore.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_QUERY_LOG_THRESHOLD_SECONDS"] == "15"
    error_message = "extra_env_vars must override the fast reader defaults."
  }
}
