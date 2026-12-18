mock_provider "aws" {
  source = "./tests/mocks/aws"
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
}

run "names_match_the_api_ts_contract" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }

  assert {
    condition     = aws_ecs_cluster.pools.name == "bt-test-dedicated-pools"
    error_message = "The pools cluster must be <deployment>-dedicated-pools."
  }

  assert {
    condition = {
      for size, provider in aws_ecs_capacity_provider.pool_host : size => provider.name
      } == {
      s  = "bt-test-dedicated-pools-brainstore-s"
      m  = "bt-test-dedicated-pools-brainstore-m"
      l  = "bt-test-dedicated-pools-brainstore-l"
      xl = "bt-test-dedicated-pools-brainstore-xl"
    }
    error_message = "api-ts derives capacity provider names as <cluster>-brainstore-<size>."
  }

  assert {
    condition = {
      for size, task_definition in aws_ecs_task_definition.brainstore_reader : size => task_definition.family
      } == {
      s  = "bt-test-dedicated-pools-brainstore-reader-s"
      m  = "bt-test-dedicated-pools-brainstore-reader-m"
      l  = "bt-test-dedicated-pools-brainstore-reader-l"
      xl = "bt-test-dedicated-pools-brainstore-reader-xl"
    }
    error_message = "api-ts derives task definition families as <cluster>-brainstore-reader-<size>."
  }
}

run "task_definitions_use_container_port_4000_and_no_plaintext_secrets" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }

  assert {
    condition = alltrue([
      for task_definition in aws_ecs_task_definition.brainstore_reader :
      task_definition.network_mode == "host"
      && jsondecode(task_definition.container_definitions)[0].name == "brainstore"
      && jsondecode(task_definition.container_definitions)[0].portMappings == [{ containerPort = 4000, hostPort = 4000, protocol = "tcp" }]
    ])
    error_message = "api-ts wires pool services to container brainstore on port 4000, on host networking like modules/brainstore-ecs."
  }

  assert {
    condition = alltrue([
      for task_definition in aws_ecs_task_definition.brainstore_reader :
      length(setintersection(
        toset([for env in jsondecode(task_definition.container_definitions)[0].environment : env.name]),
        toset(["BRAINSTORE_LICENSE_KEY", "BRAINSTORE_METADATA_URI", "BRAINSTORE_WAL_URI", "BRAINSTORE_REDIS_URI", "BRAINSTORE_XACT_MANAGER_URI", "FUNCTION_SECRET_KEY", "SERVICE_TOKEN_SECRET_KEY"]),
      )) == 0
      && toset([for secret in jsondecode(task_definition.container_definitions)[0].secrets : secret.name]) == toset(["BRAINSTORE_LICENSE_KEY", "BRAINSTORE_METADATA_URI", "BRAINSTORE_WAL_URI", "BRAINSTORE_REDIS_URI", "BRAINSTORE_XACT_MANAGER_URI", "FUNCTION_SECRET_KEY", "SERVICE_TOKEN_SECRET_KEY"])
    ])
    error_message = "Secrets must come from Secrets Manager through valueFrom, never from the plain environment."
  }

  assert {
    condition = alltrue([
      for task_definition in aws_ecs_task_definition.brainstore_reader : alltrue([
        { for secret in jsondecode(task_definition.container_definitions)[0].secrets : secret.name => secret.valueFrom }["BRAINSTORE_METADATA_URI"] == "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-url:::99999999-8888-7777-6666-555555555555",
        { for secret in jsondecode(task_definition.container_definitions)[0].secrets : secret.name => secret.valueFrom }["FUNCTION_SECRET_KEY"] == "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring",
        { for secret in jsondecode(task_definition.container_definitions)[0].secrets : secret.name => secret.valueFrom }["SERVICE_TOKEN_SECRET_KEY"] == "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-token-keyring",
      ])
    ])
    error_message = "The Postgres URL must be pinned to its version, and the function and service token secrets must come from their own inputs."
  }

  assert {
    condition = alltrue([
      for task_definition in aws_ecs_task_definition.brainstore_reader :
      task_definition.task_role_arn == "arn:aws:iam::123456789012:role/bt-test-brainstore"
    ])
    error_message = "Pool readers must run as the Brainstore role, as the CloudFormation pools do."
  }

  assert {
    condition = {
      for size, task_definition in aws_ecs_task_definition.brainstore_reader :
      size => one([for env in jsondecode(task_definition.container_definitions)[0].environment : env.value if env.name == "BRAINSTORE_OBJECT_STORE_CACHE_FILE_SIZE"])
    } == { s = "160gb", m = "320gb", l = "640gb", xl = "1280gb" }
    error_message = "Cache sizes must match the US pool sizes."
  }
}

run "hosts_scale_from_zero_with_ecs_managed_capacity" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }

  variables {
    max_instances_per_size = 16
  }

  assert {
    condition = alltrue([
      for asg in aws_autoscaling_group.pool_host :
      asg.min_size == 0 && asg.max_size == 16 && asg.protect_from_scale_in
    ])
    error_message = "Pool ASGs must start at 0, use the size maximum, and protect instances for ECS managed termination."
  }

  assert {
    condition = alltrue([
      for asg in aws_autoscaling_group.pool_host :
      asg.force_delete && asg.instance_refresh[0].preferences[0].scale_in_protected_instances == "Refresh"
    ])
    error_message = "Pool ASGs must refresh protected hosts on a new launch template and delete without waiting on protected hosts."
  }

  assert {
    condition     = aws_iam_instance_profile.pool_host.role == "bt-test-brainstore"
    error_message = "Pool hosts must use the Brainstore role."
  }

  assert {
    condition = {
      for size, asg in aws_autoscaling_group.pool_host :
      size => asg.mixed_instances_policy[0].launch_template[0].override[0].instance_type
    } == { s = "r8gd.xlarge", m = "r8gd.2xlarge", l = "r8gd.4xlarge", xl = "r8gd.8xlarge" }
    error_message = "Pool sizes must use the US instance types."
  }

  assert {
    condition     = aws_launch_template.pool_host.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "Pool hosts use IMDS hop limit 1: Brainstore runs on host networking."
  }

  assert {
    condition     = length(aws_ecs_cluster_capacity_providers.pools.default_capacity_provider_strategy) == 0
    error_message = "The pools cluster must not have a default capacity provider strategy."
  }
}

run "pools_alb_defaults_to_no_pool_route" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }

  assert {
    condition = alltrue([
      for listener in aws_lb_listener.pools :
      listener.port == 4000
      && listener.default_action[0].type == "fixed-response"
      && listener.default_action[0].fixed_response[0].status_code == "503"
      && listener.default_action[0].fixed_response[0].message_body == "no-pool-route"
    ])
    error_message = "The pool listener must default to a 503 no-pool-route on port 4000, so the API retries on the shared readers."
  }

  assert {
    condition = (
      keys(aws_vpc_security_group_ingress_rule.pools_alb_ingress_from_authorized_security_groups) == ["API"]
      && aws_vpc_security_group_ingress_rule.pools_alb_ingress_from_authorized_security_groups["API"].referenced_security_group_id == "sg-api"
      && aws_vpc_security_group_ingress_rule.pools_alb_ingress_from_authorized_security_groups["API"].from_port == 4000
    )
    error_message = "Only the authorized security groups may reach the pools ALB on port 4000."
  }
}

run "alb_count_generates_suffixes" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }

  variables {
    alb_count = 3
  }

  assert {
    condition = (
      keys(aws_lb.pools) == ["01", "02", "03"]
      && keys(aws_lb_listener.pools) == ["01", "02", "03"]
      && aws_lb.pools["03"].name == "bt-test-pools-03"
      && alltrue([for alb in aws_lb.pools : alb.internal && alb.subnets == toset(var.private_subnet_ids)])
    )
    error_message = "alb_count must create internal pool ALBs and listeners with suffixes 01..NN in the private subnets."
  }
}

run "rejects_fractional_alb_count" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }

  variables {
    alb_count = 1.5
  }

  expect_failures = [
    var.alb_count,
  ]
}

run "rejects_secret_keys_in_extra_env_vars" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }

  variables {
    extra_env_vars = { DD_API_KEY = "plaintext" }
  }

  expect_failures = [
    var.extra_env_vars,
  ]
}

run "writer_backlog_on_host_network" {
  command = plan
  module {
    source = "./modules/brainstore-pools"
  }
  variables {
    ecs_backlog_namespace = "Braintrust/bt-test/ECSReaders"
  }
  assert {
    condition = alltrue([for task in aws_ecs_task_definition.brainstore_reader :
      task.network_mode == "host" &&
      { for e in jsondecode(task.container_definitions)[0].environment : e.name => e.value }["BRAINSTORE_STATSD_ENDPOINT"] == "127.0.0.1:8135"
    ])
    error_message = "ECS readers must send backlog to the local CloudWatch agent."
  }
}
