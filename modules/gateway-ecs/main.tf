locals {
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)

  nofile_ulimits = [{
    name      = "nofile"
    softLimit = 1048576
    hardLimit = 1048576
  }]

  container_name        = "gateway"
  container_port        = 8080
  observability_enabled = var.internal_observability_enabled
  datadog_agent_enabled = local.observability_enabled && var.internal_observability_agent_enabled
  # With the Datadog agent, metrics stay on the agent. OTLP_HTTP_LOGS_TRACES_ENDPOINT
  # moves logs and traces together, so it points at Pulse only when
  # monitoring_telemetry includes both. Without the agent, all OTLP goes to Pulse.
  pulse_signals     = [for signal in split(",", lower(var.monitoring_telemetry)) : trimspace(signal)]
  pulse_logs_traces = contains(local.pulse_signals, "logs") && contains(local.pulse_signals, "traces")
  # Pin the secret version in valueFrom so rotating the key revises the task definition and rolls the service.
  # Format: arn:...:secret:name:json-key:version-stage:version-id
  # Empty json-key = full secret string; empty stage pins by version-id only.
  observability_api_key_value_from = "${var.internal_observability_api_key_secret_arn}:::${var.internal_observability_api_key_secret_version}"
  gateway_version_tag              = element(reverse(split(":", var.container_image)), 0)
  unsafe_url_request_mode          = var.unsafe_url_request_mode == null ? "" : trimspace(var.unsafe_url_request_mode)
  url_security_dns_servers         = var.url_security_dns_servers == null ? "" : trimspace(var.url_security_dns_servers)
  url_security_allow_cidrs         = var.url_security_allow_cidrs == null ? "" : trimspace(var.url_security_allow_cidrs)
  url_security_env_vars = merge(
    local.unsafe_url_request_mode != "" ? {
      BRAINTRUST_UNSAFE_URL_REQUEST_MODE = local.unsafe_url_request_mode
    } : {},
    local.url_security_dns_servers != "" ? {
      BRAINTRUST_URL_SECURITY_DNS_SERVERS = local.url_security_dns_servers
    } : {},
    local.url_security_allow_cidrs != "" ? {
      BRAINTRUST_URL_SECURITY_ALLOW_CIDRS = local.url_security_allow_cidrs
    } : {}
  )
  # ECS secrets valueFrom: arn:aws:secretsmanager:...:secret:name:json-key:version-stage:version-id
  # Empty json-key and version-stage with a version-id pins the full secret string.
  redis_url_secret_value_from = "${var.redis_url_secret_arn}:::${var.redis_url_secret_version_id}"
  # Skip default Redis URL secrets when the caller overrides that env via extra_env_vars;
  # otherwise ECS secrets would clobber the override.
  gateway_redis_cache_secret_env = [
    for name in ["COMPLETIONS_CACHE_REDIS_URL", "AUTH_CACHE_REDIS_URL"] : {
      name      = name
      valueFrom = local.redis_url_secret_value_from
    } if !contains(keys(var.extra_env_vars), name)
  ]
  base_env_vars = merge({
    ORG_NAME                    = var.org_name
    ALLOWED_ORG_IDS             = var.allowed_org_ids
    GATEWAY_ENV                 = "production"
    GATEWAY_REGION              = data.aws_region.current.region
    BRAINTRUST_APP_URL          = var.braintrust_app_url
    OVERRIDE_BRAINTRUST_API_URL = var.braintrust_api_url

    GATEWAY_JSON_LOGS  = "true"
    OTLP_HTTP_ENDPOINT = local.datadog_agent_enabled ? "http://localhost:4318" : "https://pulse.braintrust.dev/otel"
    },
    local.url_security_env_vars,
    var.usage_signing_key != null ? {
      GATEWAY_USAGE_SIGNING_KEY_ARN       = var.usage_signing_key.arn
      GATEWAY_USAGE_LOCAL_SIGNING_KEY_ARN = var.usage_signing_key.arn
      GATEWAY_USAGE_HOSTED_API_URLS       = lookup(var.extra_env_vars, "OVERRIDE_BRAINTRUST_API_URL", var.braintrust_api_url)
    } : {},
    local.observability_enabled ? {
      DD_ENV     = var.internal_observability_env_name
      DD_VERSION = local.gateway_version_tag
    } : {},
    local.datadog_agent_enabled && local.pulse_logs_traces ? {
      OTLP_HTTP_LOGS_TRACES_ENDPOINT = "https://pulse.braintrust.dev/otel"
    } : {},
    local.observability_enabled && trimspace(var.internal_observability_trace_disabled_plugins) != "" ? {
      DD_TRACE_DISABLED_PLUGINS = var.internal_observability_trace_disabled_plugins
    } : {},
  )
  merged_env_vars = merge(
    local.base_env_vars,
    { GATEWAY_KEEP_ALIVE_SECONDS = tostring(var.alb_idle_timeout + 60) },
    var.extra_env_vars,
  )
  # Pin the secret version in valueFrom so rotating the key revises the task definition and rolls the service.
  # Format: arn:...:secret:name:json-key:version-stage:version-id
  # Empty json-key = full secret string; empty stage pins by version-id only.
  gateway_secrets = concat(
    [{
      name      = "BRAINSTORE_LICENSE_KEY"
      valueFrom = "${var.brainstore_license_key_secret_arn}:::${var.brainstore_license_key_secret_version}"
    }],
    var.extra_secrets,
  )

  gateway_container_definition = {
    name      = local.container_name
    image     = var.container_image
    essential = true
    ulimits   = local.nofile_ulimits
    portMappings = [
      {
        containerPort = local.container_port
        hostPort      = local.container_port
        protocol      = "tcp"
      }
    ]
    environment = [
      for key in sort(keys(local.merged_env_vars)) : {
        name  = key
        value = local.merged_env_vars[key]
      }
    ]
    secrets = concat(
      local.gateway_secrets,
      var.custom_ca_bundle_secret_arn == null ? [] : [{
        name      = "BRAINTRUST_CUSTOM_CA_BUNDLE"
        valueFrom = var.custom_ca_bundle_secret_arn
      }],
      local.gateway_redis_cache_secret_env,
    )
    dependsOn = [
      for dep in [
        {
          containerName = "datadog-agent"
          condition     = "START"
        }
      ] : dep if local.datadog_agent_enabled
    ]
    logConfiguration = local.gateway_log_configuration
  }

  observability_sidecars = [
    for sidecar in [
      {
        name           = "datadog-agent"
        essential      = true
        image          = "public.ecr.aws/datadog/agent:7"
        mountPoints    = []
        portMappings   = []
        systemControls = []
        volumesFrom    = []
        logConfiguration = {
          logDriver = "awslogs"
          options = {
            awslogs-group         = aws_cloudwatch_log_group.service.name
            awslogs-region        = data.aws_region.current.region
            awslogs-stream-prefix = "datadog-agent"
          }
        }
        environment = [
          {
            name  = "ECS_FARGATE"
            value = "true"
          },
          {
            name  = "DD_SITE"
            value = "${var.internal_observability_region}.datadoghq.com"
          },
          {
            name  = "DD_ENV"
            value = var.internal_observability_env_name
          },
          {
            name  = "DD_SERVICE"
            value = "gateway"
          },
          {
            name  = "DD_VERSION"
            value = local.gateway_version_tag
          },
          {
            name  = "DD_PROCESS_AGENT_ENABLED"
            value = "true"
          },
          {
            name  = "DD_OTLP_CONFIG_RECEIVER_PROTOCOLS_HTTP_ENDPOINT"
            value = "0.0.0.0:4318"
          },
          {
            name  = "DD_LOGS_ENABLED"
            value = "true"
          },
          {
            name  = "DD_OTLP_CONFIG_LOGS_ENABLED"
            value = "true"
          }
        ]
        secrets = [
          {
            name      = "DD_API_KEY"
            valueFrom = local.observability_api_key_value_from
          }
        ]
        healthCheck = {
          command     = ["CMD-SHELL", "agent health"]
          interval    = 30
          retries     = 3
          startPeriod = 15
          timeout     = 5
        }
      }
    ] : sidecar if local.datadog_agent_enabled
  ]

  gateway_log_configuration = {
    logDriver = "awslogs"
    options = {
      awslogs-group         = aws_cloudwatch_log_group.service.name
      awslogs-region        = data.aws_region.current.region
      awslogs-stream-prefix = "gateway"
    }
  }

  valid_fargate_memory_by_cpu = {
    "256"   = [512, 1024, 2048]
    "512"   = [1024, 2048, 3072, 4096]
    "1024"  = [2048, 3072, 4096, 5120, 6144, 7168, 8192]
    "2048"  = [for value in range(4096, 16385, 1024) : value]
    "4096"  = [for value in range(8192, 30721, 1024) : value]
    "8192"  = [for value in range(16384, 61441, 4096) : value]
    "16384" = [for value in range(32768, 122881, 8192) : value]
  }
}

data "aws_region" "current" {}

resource "aws_ecs_task_definition" "gateway" {
  family                   = "${var.deployment_name}-gateway"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = tostring(var.cpu)
  memory                   = tostring(var.memory)
  execution_role_arn       = var.task_execution_role_arn
  task_role_arn            = var.task_role_arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = var.cpu_architecture
  }

  container_definitions = jsonencode(concat([local.gateway_container_definition], local.observability_sidecars))

  tags = merge({
    Name = "${var.deployment_name}-gateway"
  }, local.common_tags)

  lifecycle {
    precondition {
      condition     = contains(keys(local.valid_fargate_memory_by_cpu), tostring(var.cpu))
      error_message = "cpu must be a valid Fargate CPU value: 256, 512, 1024, 2048, 4096, 8192, or 16384."
    }
    precondition {
      condition     = contains(local.valid_fargate_memory_by_cpu[tostring(var.cpu)], var.memory)
      error_message = "memory must be a valid Fargate memory value for the configured cpu."
    }
  }
}

resource "terraform_data" "gateway_http_listener" {
  input = var.gateway_http_listener_arn
}

resource "aws_ecs_service" "gateway" {
  name                              = "${var.deployment_name}-gateway"
  cluster                           = var.ecs_cluster_arn
  task_definition                   = aws_ecs_task_definition.gateway.arn
  desired_count                     = var.min_capacity
  launch_type                       = "FARGATE"
  enable_execute_command            = var.enable_execute_command
  health_check_grace_period_seconds = 60
  wait_for_steady_state             = true

  # This causes instant rollbacks on first deploy. Must be off. (Same as api-ecs.)
  sigint_rollback = false

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = false
  }

  dynamic "load_balancer" {
    for_each = var.additional_target_group_arns

    content {
      target_group_arn = load_balancer.value
      container_name   = local.container_name
      container_port   = local.container_port
    }
  }

  load_balancer {
    target_group_arn = var.target_group_arn
    container_name   = local.container_name
    container_port   = local.container_port
  }

  depends_on = [
    terraform_data.gateway_http_listener,
    aws_vpc_security_group_ingress_rule.task_ingress_from_authorized_security_groups,
  ]

  lifecycle {
    ignore_changes = [desired_count]
  }

  tags = merge({
    Name = "${var.deployment_name}-gateway"
  }, local.common_tags)
}
