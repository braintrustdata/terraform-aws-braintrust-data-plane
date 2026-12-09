# Internal Datadog agent, one per host. Ported from the US CloudFormation ECS
# cluster agent (EcsDatadogAgentTaskDefinition), with the API key as a secret.

resource "aws_iam_role" "datadog_agent_task" {
  count = var.internal_observability_enabled ? 1 : 0

  name                 = "${local.name}-datadog-task"
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = "${local.name}-datadog-task"
  }, local.iam_tags)
}

resource "aws_iam_role_policy" "datadog_agent_task_tags" {
  count = var.internal_observability_enabled ? 1 : 0

  name = "datadog-agent-tag-collection"
  role = aws_iam_role.datadog_agent_task[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowReadTagsForDatadog"
        Effect = "Allow"
        Action = [
          "ec2:DescribeTags",
          "ecs:ListTagsForResource",
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_ecs_task_definition" "datadog_agent" {
  count      = var.internal_observability_enabled ? 1 : 0
  depends_on = [aws_iam_role_policy.task_execution_secrets]

  family                   = "${local.name}-datadog-agent"
  requires_compatibilities = ["EC2"]
  network_mode             = "host"
  pid_mode                 = "host"
  execution_role_arn       = aws_iam_role.task_execution.arn
  task_role_arn            = aws_iam_role.datadog_agent_task[0].arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  volume {
    name      = "docker_sock"
    host_path = "/var/run/docker.sock"
  }

  volume {
    name      = "proc"
    host_path = "/proc/"
  }

  volume {
    name      = "cgroup"
    host_path = "/sys/fs/cgroup/"
  }

  volume {
    name      = "pointdir"
    host_path = "/opt/datadog-agent/run"
  }

  volume {
    name      = "containers_root"
    host_path = "/var/lib/docker/containers/"
  }

  container_definitions = jsonencode([{
    name              = "datadog-agent"
    image             = "public.ecr.aws/datadog/agent:7"
    essential         = true
    cpu               = 256
    memoryReservation = local.datadog_memory_reservation

    portMappings = [{
      containerPort = 4318
      hostPort      = 4318
      protocol      = "tcp"
    }]

    mountPoints = [
      { sourceVolume = "docker_sock", containerPath = "/var/run/docker.sock", readOnly = true },
      { sourceVolume = "proc", containerPath = "/host/proc", readOnly = true },
      { sourceVolume = "cgroup", containerPath = "/host/sys/fs/cgroup", readOnly = true },
      { sourceVolume = "pointdir", containerPath = "/opt/datadog-agent/run", readOnly = false },
      { sourceVolume = "containers_root", containerPath = "/var/lib/docker/containers", readOnly = true },
    ]

    environment = [
      { name = "DD_SITE", value = "${var.internal_observability_region}.datadoghq.com" },
      { name = "DD_ENV", value = var.internal_observability_env_name },
      { name = "DD_DOGSTATSD_NON_LOCAL_TRAFFIC", value = "true" },
      { name = "DD_OTLP_CONFIG_RECEIVER_PROTOCOLS_HTTP_ENDPOINT", value = "0.0.0.0:4318" },
      { name = "DD_LOGS_ENABLED", value = "false" },
      { name = "DD_LOGS_CONFIG_CONTAINER_COLLECT_ALL", value = "false" },
      { name = "DD_PROCESS_AGENT_ENABLED", value = "true" },
      { name = "DD_COLLECT_EC2_TAGS", value = "true" },
      { name = "DD_COLLECT_EC2_TAGS_USE_IMDS", value = "true" },
      { name = "DD_ECS_COLLECT_RESOURCE_TAGS_EC2", value = "true" },
      { name = "DD_APM_ENABLED", value = "false" },
      { name = "DD_OTLP_CONFIG_TRACES_ENABLED", value = "false" },
    ]

    secrets = [{
      name      = "DD_API_KEY"
      valueFrom = "${var.internal_observability_api_key_secret_arn}:::${var.internal_observability_api_key_secret_version}"
    }]

    healthCheck = {
      command     = ["CMD-SHELL", "agent health"]
      interval    = 30
      retries     = 3
      startPeriod = 15
      timeout     = 5
    }

    logConfiguration = {
      logDriver = "json-file"
      options = {
        max-size = "10m"
        max-file = "1"
      }
    }
  }])

  tags = merge({
    Name = "${local.name}-datadog-agent"
  }, local.common_tags)
}

# A DAEMON service can't use a capacity provider strategy, and would otherwise
# run on every EC2 host in the shared cluster.
resource "aws_ecs_service" "datadog_agent" {
  count = var.internal_observability_enabled ? 1 : 0

  name                    = "datadog-agent-${var.fleet_name}"
  cluster                 = var.ecs_cluster_arn
  task_definition         = aws_ecs_task_definition.datadog_agent[0].arn
  launch_type             = "EC2"
  scheduling_strategy     = "DAEMON"
  propagate_tags          = "SERVICE"
  enable_ecs_managed_tags = true

  placement_constraints {
    type       = "memberOf"
    expression = "attribute:${local.fleet_attribute} == ${var.fleet_name}"
  }

  # On destroy, the host agent needs its ECS policy until the daemon's tasks
  # have stopped; the instance profile depends on it through
  # brainstore_iam_role_name.
  depends_on = [
    aws_iam_instance_profile.host,
    aws_iam_role_policy_attachment.task_execution_default,
  ]

  tags = merge({
    Name = "datadog-agent-${var.fleet_name}"
  }, local.common_tags)
}
