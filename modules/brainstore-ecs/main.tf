locals {
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
  # Marks IAM this module owns. Merged last so callers can't override it.
  iam_tags = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })

  name = "${var.deployment_name}-brainstore-${var.fleet_name}"
  # ALB and target group names allow 32 characters.
  lb_name = "${var.deployment_name}-bs-${var.fleet_name}"
  awsvpc  = var.network_mode == "awsvpc"
  # Same length as lb_name, so it fits the 32 character limit as well.
  target_group_name = local.awsvpc ? "${var.deployment_name}-bi-${var.fleet_name}" : local.lb_name
  # The security group the ALB sends traffic to: the task ENIs with awsvpc, the
  # hosts otherwise.
  alb_target_security_group_id = local.awsvpc ? aws_security_group.task[0].id : aws_security_group.host.id
  # Not brainstore-reader-<pool>: Brainstore reads that service name as a pool.
  service_name = coalesce(var.service_name, "brainstore-${var.fleet_name}-${var.role}")
  # e.g. BurstReader, as the EC2 fleets tag Reader, FastReader, and Writer.
  brainstore_role_tag = coalesce(var.role_tag, replace(title("${var.fleet_name} ${replace(var.role, "_", " ")}"), " ", ""))
  host_role_tag       = coalesce(var.host_role_tag, local.brainstore_role_tag)

  # Same as the Brainstore EC2 fast readers. extra_env_vars can override it.
  role_env_vars = var.role == "fast_reader" ? { BRAINSTORE_QUERY_LOG_THRESHOLD_SECONDS = "3" } : {}
  # ECS container instance attribute that marks this fleet's hosts in the shared
  # cluster.
  fleet_attribute = "brainstore-fleet"

  container_name = "brainstore"
  container_port = 4000
  cache_dir      = "/mnt/tmp/brainstore"

  # The same share of host memory as the CloudFormation ECS readers (7/8). ECS
  # registers about 91% of the nominal memory, so the Datadog agent's share
  # comes out of the 7/8 for both tasks to fit on hosts down to 8 GiB. The
  # reservation is soft: Brainstore can still use the rest of the host.
  datadog_memory_reservation = 512
  memory_reservation = floor(data.aws_ec2_instance_type.host.memory_size * 0.875) - (
    var.internal_observability_enabled ? local.datadog_memory_reservation : 0
  )
  # Same as the Brainstore EC2 readers.
  cache_file_size = "${floor(data.aws_ec2_instance_type.host.total_instance_storage * 0.9)}gb"

  brainstore_s3_bucket_id    = split(":::", var.brainstore_s3_bucket_arn)[1]
  lambda_responses_bucket_id = split(":::", var.lambda_responses_s3_bucket_arn)[1]
  code_bundle_bucket_id      = split(":::", var.code_bundle_s3_bucket_arn)[1]
  locks_s3_path              = trimprefix(var.locks_s3_path, "/")

  # ECS secrets valueFrom: arn:aws:secretsmanager:...:secret:name:json-key:version-stage:version-id
  # Empty json-key and version-stage with a version-id pins the full secret string.
  database_url_secret_value_from = "${var.database_url_secret_arn}:::${var.database_url_secret_version_id}"
  redis_url_secret_value_from    = "${var.redis_url_secret_arn}:::${var.redis_url_secret_version_id}"
  license_key_secret_value_from  = "${var.license_key_secret_arn}:::${var.license_key_secret_version}"

  # Strip optional :json-key:version-stage:version-id so IAM Resource is the secret ARN.
  extra_secret_arns = [
    for s in var.extra_secrets : regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom)
  ]

  # Same default as the Brainstore EC2 readers: the Datadog agent forwards only metrics.
  default_otlp_env_vars = var.internal_observability_enabled ? { BRAINSTORE_OTLP_TELEMETRY = "metrics" } : {}

  # Plain environment, matching the Brainstore EC2 readers (modules/brainstore-ec2
  # user data). Secrets are injected through the container `secrets` below.
  env_vars = merge(
    {
      BRAINSTORE_VERBOSE                      = "1"
      BRAINSTORE_PORT                         = tostring(local.container_port)
      BRAINSTORE_INDEX_URI                    = "s3://${local.brainstore_s3_bucket_id}/brainstore/index"
      BRAINSTORE_REALTIME_WAL_URI             = "s3://${local.brainstore_s3_bucket_id}/brainstore/wal"
      BRAINSTORE_LOCKS_URI                    = "s3://${local.brainstore_s3_bucket_id}/${local.locks_s3_path}"
      BRAINSTORE_CACHE_DIR                    = local.cache_dir
      BRAINSTORE_OBJECT_STORE_CACHE_FILE_SIZE = local.cache_file_size
      BRAINSTORE_RESPONSE_CACHE_URI           = "s3://${local.lambda_responses_bucket_id}/brainstore-cache"
      BRAINSTORE_CODE_BUNDLE_URI              = "s3://${local.code_bundle_bucket_id}"
      BRAINSTORE_READER_ONLY_MODE             = "true"
      BRAINSTORE_CONTROL_PLANE_TELEMETRY      = var.monitoring_telemetry
      BRAINTRUST_API_URL                      = var.braintrust_api_url
      BRAINSTORE_AI_PROXY_URL                 = var.braintrust_api_url
      NO_COLOR                                = "1"
      AWS_DEFAULT_REGION                      = data.aws_region.current.region
      AWS_REGION                              = data.aws_region.current.region
    },
    var.skip_pg_for_brainstore_objects != "" ? {
      BRAINSTORE_ASYNC_SCORING_OBJECTS   = var.skip_pg_for_brainstore_objects
      BRAINSTORE_LOG_AUTOMATIONS_OBJECTS = var.skip_pg_for_brainstore_objects
    } : {},
    local.default_otlp_env_vars,
    local.role_env_vars,
    var.extra_env_vars,
    var.ecs_backlog_namespace != null ? { BRAINSTORE_STATSD_ENDPOINT = "127.0.0.1:8135" } : {},
    var.internal_observability_enabled ? module.datadog_agent_telemetry.otlp_env_vars : {},
  )

  container_secrets = concat(
    [
      { name = "BRAINSTORE_LICENSE_KEY", valueFrom = local.license_key_secret_value_from },
      { name = "BRAINSTORE_METADATA_URI", valueFrom = local.database_url_secret_value_from },
      { name = "BRAINSTORE_WAL_URI", valueFrom = local.database_url_secret_value_from },
      { name = "BRAINSTORE_REDIS_URI", valueFrom = local.redis_url_secret_value_from },
      { name = "BRAINSTORE_XACT_MANAGER_URI", valueFrom = local.redis_url_secret_value_from },
      { name = "FUNCTION_SECRET_KEY", valueFrom = var.function_secret_arn },
      { name = "SERVICE_TOKEN_SECRET_KEY", valueFrom = var.service_token_secret_arn },
    ],
    var.custom_ca_bundle_secret_arn == null ? [] : [
      { name = "BRAINTRUST_CUSTOM_CA_BUNDLE", valueFrom = var.custom_ca_bundle_secret_arn },
    ],
    var.extra_secrets,
  )
}

data "aws_region" "current" {}

data "aws_ec2_instance_type" "host" {
  instance_type = var.instance_type

  lifecycle {
    postcondition {
      condition     = self.total_instance_storage != null
      error_message = "Instance type ${var.instance_type} has no local instance storage. Brainstore requires ephemeral NVMe storage for caching. Use an instance type with local storage."
    }

    postcondition {
      condition     = contains(self.supported_architectures, "arm64")
      error_message = "Instance type ${var.instance_type} is not arm64. The ECS hosts and Brainstore task run on Graviton."
    }

    postcondition {
      condition     = self.memory_size >= 8192
      error_message = "Instance type ${var.instance_type} has less than 8 GiB of memory. Brainstore hosts need at least 8 GiB."
    }
  }
}

module "datadog_agent_telemetry" {
  source = "../datadog-agent-telemetry"

  env_vars = var.internal_observability_enabled ? merge({ BRAINSTORE_CONTROL_PLANE_TELEMETRY = var.monitoring_telemetry }, local.default_otlp_env_vars, var.extra_env_vars) : {}
}

resource "aws_cloudwatch_log_group" "brainstore" {
  name              = "/braintrust/${var.deployment_name}/brainstore-${var.fleet_name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn

  tags = merge({
    Name = "${local.name}-logs"
  }, local.common_tags)
}

resource "aws_ecs_task_definition" "brainstore" {
  depends_on = [aws_iam_role_policy.task_execution_secrets]

  family                   = local.name
  requires_compatibilities = ["EC2"]
  # Host networking, like the Brainstore EC2 readers: with an IMDS hop limit
  # of 1, Brainstore still reads EC2 metadata and tags for its telemetry. Or
  # awsvpc, see var.network_mode.
  network_mode       = var.network_mode
  execution_role_arn = aws_iam_role.task_execution.arn
  task_role_arn      = var.brainstore_iam_role_arn

  lifecycle {
    # The Datadog agent stays on host networking, so localhost in an awsvpc task
    # is the task, not the agent. Pulse must carry every signal.
    precondition {
      condition = !local.awsvpc || !var.internal_observability_enabled || (
        module.datadog_agent_telemetry.otlp_env_vars["BRAINSTORE_OTLP_HTTP_ENDPOINT"] == ""
      )
      error_message = "With network_mode = \"awsvpc\", readers can't reach the host Datadog agent. Set monitoring_telemetry so that Pulse sends every OTLP signal."
    }

    # The CloudWatch agent that receives the backlog StatsD metrics listens on
    # the host loopback.
    precondition {
      condition     = !local.awsvpc || var.ecs_backlog_namespace == null
      error_message = "With network_mode = \"awsvpc\", readers can't reach the host CloudWatch agent that reports ECS backlog. Use network_mode = \"host\" or turn off ECS backlog reporting."
    }
  }

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  volume {
    name      = "brainstore-cache"
    host_path = local.cache_dir
  }

  container_definitions = jsonencode([{
    name              = local.container_name
    image             = "public.ecr.aws/braintrust/brainstore:${var.brainstore_version}"
    essential         = true
    user              = "braintrust"
    command           = ["web", "--reader-only-mode"]
    memoryReservation = local.memory_reservation

    portMappings = [merge({
      containerPort = local.container_port
      protocol      = "tcp"
    }, local.awsvpc ? {} : { hostPort = local.container_port })]

    mountPoints = [{
      sourceVolume  = "brainstore-cache"
      containerPath = local.cache_dir
    }]

    ulimits = [{
      name      = "nofile"
      softLimit = 65535
      hardLimit = 65535
    }]

    linuxParameters = {
      initProcessEnabled = true
    }

    restartPolicy = {
      enabled              = true
      ignoredExitCodes     = [0]
      restartAttemptPeriod = 60
    }

    environment = [for name, value in local.env_vars : { name = name, value = value }]
    secrets     = local.container_secrets

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.brainstore.name
        awslogs-region        = data.aws_region.current.region
        awslogs-stream-prefix = "brainstore"
      }
    }
  }])

  tags = merge({
    Name = local.name
  }, local.common_tags)
}

# The static host port places one task per host; with awsvpc, distinctInstance
# does. A deployment starts the new tasks on new hosts before it stops the old
# ones.
resource "aws_ecs_service" "brainstore" {
  name                               = local.service_name
  cluster                            = var.ecs_cluster_arn
  task_definition                    = aws_ecs_task_definition.brainstore.arn
  desired_count                      = var.min_count
  force_new_deployment               = true
  propagate_tags                     = "SERVICE"
  enable_ecs_managed_tags            = true
  health_check_grace_period_seconds  = 60
  wait_for_steady_state              = true
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  # This causes instant rollbacks on first deploy. Must be off.
  sigint_rollback = false

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.host.name
    weight            = 1
  }

  dynamic "placement_constraints" {
    for_each = local.awsvpc ? [1] : []
    content {
      type = "distinctInstance"
    }
  }

  dynamic "network_configuration" {
    for_each = local.awsvpc ? [1] : []
    content {
      subnets = var.private_subnet_ids
      security_groups = [
        aws_security_group.task[0].id,
        var.brainstore_instance_security_group_id,
      ]
      assign_public_ip = false
    }
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.brainstore.arn
    container_name   = local.container_name
    container_port   = local.container_port
  }

  # ECS requires the target group to be attached to the ALB before it creates
  # the service. On destroy, the host agent needs its ECS policy until the
  # service's tasks have stopped; the instance profile depends on it through
  # brainstore_iam_role_name.
  depends_on = [
    aws_lb_listener.brainstore,
    aws_iam_instance_profile.host,
    aws_iam_role_policy_attachment.task_execution_default,
  ]

  lifecycle {
    ignore_changes = [desired_count]
  }

  tags = merge({
    Name           = local.service_name
    BrainstoreRole = local.brainstore_role_tag
  }, local.common_tags)
}

resource "aws_appautoscaling_target" "brainstore" {
  max_capacity       = var.max_count
  min_capacity       = var.min_count
  resource_id        = "service/${var.ecs_cluster_name}/${aws_ecs_service.brainstore.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"

  tags = local.common_tags
}

# The task reserves no CPU, so service CPU is the task's share of its host's
# CPU (one task per host). Checked on a live deployment: saturating every
# host vCPU reads ~100% and scales the service out.
resource "aws_appautoscaling_policy" "brainstore_cpu_target" {
  name               = "${local.name}-cpu-target"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.brainstore.resource_id
  scalable_dimension = aws_appautoscaling_target.brainstore.scalable_dimension
  service_namespace  = aws_appautoscaling_target.brainstore.service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }

    target_value       = var.cpu_target_utilization
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
  }
}
