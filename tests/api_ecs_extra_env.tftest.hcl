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

variables {
  deployment_name                       = "bt-test"
  kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/test"
  vpc_id                                = "vpc-0123456789abcdef0"
  private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  ecs_cluster_arn                       = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
  ecs_cluster_name                      = "bt-test"
  braintrust_org_name                   = "test-org"
  database_url_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
  redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
  redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  brainstore_hostname                   = "brainstore.example.internal"
  brainstore_port                       = 9000
  response_bucket                       = "bt-test-responses"
  code_bundle_bucket                    = "bt-test-code"
  function_tools_secret_arn             = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
  whitelisted_origins                   = ["https://example.com"]
  outbound_rate_limit_window_minutes    = 1
  outbound_rate_limit_max_requests      = 100
  monitoring_telemetry                  = "true"
  disable_billing_telemetry_aggregation = false
  billing_telemetry_log_level           = "info"
  quarantine_proxy_url                  = ""
  task_role_arn                         = "arn:aws:iam::123456789012:role/api-task"
  task_execution_role_arn               = "arn:aws:iam::123456789012:role/bt-test-api-ecs-task-exec"
  task_security_group_id                = "sg-0123456789abcdef0"

  braintrust_api_cpu_autoscaling = {
    target_value       = 70
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_memory_autoscaling = {
    target_value       = 75
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_event_loop_utilization_autoscaling = {
    target_value       = 70
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_event_loop_delay_autoscaling = {
    evaluation_periods = 1
    period             = 60
    cooldown           = 60
    steps              = [{ threshold_ms = 100, scaling_adjustment = 1 }]
  }
  braintrust_api_ingest_cpu_autoscaling = {
    target_value       = 70
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_ingest_memory_autoscaling = {
    target_value       = 75
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_ingest_event_loop_utilization_autoscaling = {
    target_value       = 70
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_ingest_event_loop_delay_autoscaling = {
    evaluation_periods = 1
    period             = 60
    cooldown           = 60
    steps              = [{ threshold_ms = 100, scaling_adjustment = 1 }]
  }
  braintrust_api_background_cpu_autoscaling = {
    target_value       = 70
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_background_memory_autoscaling = {
    target_value       = 75
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_background_event_loop_utilization_autoscaling = {
    target_value       = 70
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
  braintrust_api_background_event_loop_delay_autoscaling = {
    evaluation_periods = 1
    period             = 60
    cooldown           = 60
    steps              = [{ threshold_ms = 100, scaling_adjustment = 1 }]
  }

  brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
}

run "api_ecs_extra_env_and_secrets" {
  command = plan

  module {
    source = "./modules/api-ecs"
  }

  variables {
    extra_env_vars = {
      GATEWAY_URL = "http://shared.example.com"
      TEST_SHARED = "shared"
      TEST_ROLE   = "shared"
    }
    extra_env_vars_by_service = {
      "braintrust-api"            = { TEST_ROLE = "foreground" }
      "braintrust-api-ingest"     = { TEST_ROLE = "ingest", TEST_INGEST_ONLY = "ingest", GATEWAY_URL = "http://ingest.example.com" }
      "braintrust-api-background" = { TEST_ROLE = "background" }
    }
    managed_env_vars = {
      GATEWAY_URL = "http://gateway.example.com"
    }
    extra_secrets = [
      {
        name      = "LAUNCHDARKLY_SDK_KEY"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:launchdarkly-XyZ123:::01234567-89ab-cdef-0123-456789abcdef"
      }
    ]
  }

  assert {
    condition = alltrue([
      for task in [aws_ecs_task_definition.braintrust_api, aws_ecs_task_definition.braintrust_api_ingest, aws_ecs_task_definition.braintrust_api_background] :
      one([for c in jsondecode(task.container_definitions) : one([for secret in c.secrets : secret.valueFrom if secret.name == "LAUNCHDARKLY_SDK_KEY"]) if c.name == "api"]) == "arn:aws:secretsmanager:us-east-1:123456789012:secret:launchdarkly-XyZ123:::01234567-89ab-cdef-0123-456789abcdef" &&
      one([for c in jsondecode(task.container_definitions) : one([for secret in c.secrets : secret.valueFrom if secret.name == "BRAINSTORE_LICENSE_KEY"]) if c.name == "api"]) == "arn:aws:secretsmanager:us-east-1:123456789012:secret:license:::aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    ])
    error_message = "API extra secrets must be injected beside the license secret."
  }

  assert {
    condition = alltrue([
      for role, task in {
        foreground = aws_ecs_task_definition.braintrust_api
        ingest     = aws_ecs_task_definition.braintrust_api_ingest
        background = aws_ecs_task_definition.braintrust_api_background
        } : tomap({
          for entry in one([for c in jsondecode(task.container_definitions) : c.environment if c.name == "api"]) :
          entry.name => entry.value if contains(["GATEWAY_URL", "TEST_SHARED", "TEST_ROLE", "TEST_INGEST_ONLY"], entry.name)
          }) == tomap(merge(
          { GATEWAY_URL = "http://gateway.example.com", TEST_SHARED = "shared", TEST_ROLE = role },
          role == "ingest" ? { TEST_INGEST_ONLY = "ingest" } : {},
      ))
    ])
    error_message = "Each API container must keep shared variables, apply its own overrides, preserve the managed GATEWAY_URL, and only set TEST_INGEST_ONLY on ingest."
  }
}

run "api_ecs_without_internal_observability_uses_awslogs" {
  command = plan

  module {
    source = "./modules/api-ecs"
  }

  assert {
    condition = alltrue([
      for task in [aws_ecs_task_definition.braintrust_api, aws_ecs_task_definition.braintrust_api_ingest, aws_ecs_task_definition.braintrust_api_background] :
      length(jsondecode(task.container_definitions)) == 1 &&
      alltrue([
        for container in jsondecode(task.container_definitions) :
        container.name == "api" && container.logConfiguration.logDriver == "awslogs" && length(container.dependsOn) == 0
      ])
    ])
    error_message = "With internal observability off, each API task must use awslogs and run only the API container without startup dependencies."
  }
}

run "api_ecs_internal_observability_starts_both_sidecars_by_default" {
  command = plan

  module {
    source = "./modules/api-ecs"
  }

  variables {
    internal_observability_enabled                = true
    internal_observability_api_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:observability"
    internal_observability_api_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  }

  assert {
    condition = alltrue([
      for task in [aws_ecs_task_definition.braintrust_api, aws_ecs_task_definition.braintrust_api_ingest, aws_ecs_task_definition.braintrust_api_background] :
      toset([for container in jsondecode(task.container_definitions) : container.name]) == toset(["api", "log-router", "datadog-agent"]) &&
      alltrue([
        for container in jsondecode(task.container_definitions) :
        container.logConfiguration.logDriver == "awsfirelens" &&
        tomap({ for dependency in container.dependsOn : dependency.containerName => dependency.condition }) == tomap({
          log-router    = "START"
          datadog-agent = "START"
        })
        if container.name == "api"
      ])
    ])
    error_message = "With internal observability enabled, API tasks must use FireLens and wait for both sidecars to start by default."
  }
}

run "api_ecs_retains_firelens_without_datadog_agent" {
  command = plan

  module {
    source = "./modules/api-ecs"
  }

  variables {
    internal_observability_enabled                = true
    internal_observability_agent_enabled          = false
    internal_observability_api_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:observability"
    internal_observability_api_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  }

  assert {
    condition = alltrue([
      for task in [aws_ecs_task_definition.braintrust_api, aws_ecs_task_definition.braintrust_api_ingest, aws_ecs_task_definition.braintrust_api_background] :
      toset([for container in jsondecode(task.container_definitions) : container.name]) == toset(["api", "log-router"])
    ])
    error_message = "Each API task must omit the Agent and retain its log router."
  }

  assert {
    condition = alltrue(flatten([
      for task in [aws_ecs_task_definition.braintrust_api, aws_ecs_task_definition.braintrust_api_ingest, aws_ecs_task_definition.braintrust_api_background] : [
        for container in jsondecode(task.container_definitions) :
        container.logConfiguration.logDriver == "awsfirelens" &&
        toset([for dependency in container.dependsOn : dependency.containerName]) == toset(["log-router"])
        if container.name == "api"
      ]
    ]))
    error_message = "API containers must forward logs through FireLens and wait only for the log router."
  }
}

run "api_ecs_rejects_secret_in_service_env" {
  command = plan

  module {
    source = "./modules/api-ecs"
  }

  variables {
    extra_env_vars_by_service = {
      "braintrust-api-ingest" = { PG_URL = "should-fail-validation" }
    }
  }

  expect_failures = [var.extra_env_vars]
}

run "api_ecs_rejects_unknown_service_key" {
  command = plan

  module {
    source = "./modules/api-ecs"
  }

  variables {
    extra_env_vars_by_service = {
      ingest = { TEST_INGEST_ONLY = "ingest" }
    }
  }

  expect_failures = [var.extra_env_vars_by_service]
}
