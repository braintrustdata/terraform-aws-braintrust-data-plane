locals {
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
  # Marks IAM this module owns. Merged last so callers can't override it.
  iam_tags = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })

  # api-ts derives the capacity provider and task definition family names from
  # BRAINSTORE_ECS_CLUSTER_NAME, so this name is part of the app contract.
  cluster_name = "${var.deployment_name}-dedicated-pools"

  # api-ts hardcodes the container name and port when it wires pool services to
  # their target groups (api-ts/src/brainstore/pools.ts).
  container_name = "brainstore"
  container_port = 4000
  cache_dir      = "/mnt/tmp/brainstore"

  # Same instance types, memory reservations, and cache sizes as the US
  # CloudFormation stack (EcsBrainstoreReaderSizeConfig).
  sizes = {
    s  = { label = "S", instance_type = "r8gd.xlarge", memory_reservation = 28672, cache_file_size = "160gb" }
    m  = { label = "M", instance_type = "r8gd.2xlarge", memory_reservation = 57344, cache_file_size = "320gb" }
    l  = { label = "L", instance_type = "r8gd.4xlarge", memory_reservation = 114688, cache_file_size = "640gb" }
    xl = { label = "XL", instance_type = "r8gd.8xlarge", memory_reservation = 229376, cache_file_size = "1280gb" }
  }

  brainstore_s3_bucket_id    = split(":::", var.brainstore_s3_bucket_arn)[1]
  lambda_responses_bucket_id = split(":::", var.lambda_responses_s3_bucket_arn)[1]
  code_bundle_bucket_id      = split(":::", var.code_bundle_s3_bucket_arn)[1]
  locks_s3_path              = trimprefix(var.locks_s3_path, "/")

  # ECS secrets valueFrom: arn:aws:secretsmanager:...:secret:name:json-key:version-stage:version-id
  # Empty json-key and version-stage with a version-id pins the full secret string.
  database_url_secret_value_from = "${var.database_url_secret_arn}:::${var.database_url_secret_version_id}"
  redis_url_secret_value_from    = "${var.redis_url_secret_arn}:::${var.redis_url_secret_version_id}"
  license_key_secret_value_from  = "${var.license_key_secret_arn}:::${var.license_key_secret_version}"

  # Plain environment, matching the Brainstore EC2 readers (modules/brainstore-ec2
  # user data). Secrets are injected through the container `secrets` below.
  base_env_vars = merge(
    {
      BRAINSTORE_VERBOSE                 = "1"
      BRAINSTORE_PORT                    = tostring(local.container_port)
      BRAINSTORE_INDEX_URI               = "s3://${local.brainstore_s3_bucket_id}/brainstore/index"
      BRAINSTORE_REALTIME_WAL_URI        = "s3://${local.brainstore_s3_bucket_id}/brainstore/wal"
      BRAINSTORE_LOCKS_URI               = "s3://${local.brainstore_s3_bucket_id}/${local.locks_s3_path}"
      BRAINSTORE_CACHE_DIR               = local.cache_dir
      BRAINSTORE_RESPONSE_CACHE_URI      = "s3://${local.lambda_responses_bucket_id}/brainstore-cache"
      BRAINSTORE_CODE_BUNDLE_URI         = "s3://${local.code_bundle_bucket_id}"
      BRAINSTORE_READER_ONLY_MODE        = "true"
      BRAINSTORE_CONTROL_PLANE_TELEMETRY = var.monitoring_telemetry
      BRAINTRUST_API_URL                 = var.braintrust_api_url
      BRAINSTORE_AI_PROXY_URL            = var.braintrust_api_url
      NO_COLOR                           = "1"
      AWS_DEFAULT_REGION                 = data.aws_region.current.region
      AWS_REGION                         = data.aws_region.current.region
    },
    var.skip_pg_for_brainstore_objects != "" ? {
      BRAINSTORE_ASYNC_SCORING_OBJECTS   = var.skip_pg_for_brainstore_objects
      BRAINSTORE_LOG_AUTOMATIONS_OBJECTS = var.skip_pg_for_brainstore_objects
    } : {},
    var.extra_env_vars,
    var.ecs_backlog_namespace != null ? { BRAINSTORE_STATSD_ENDPOINT = "127.0.0.1:8135" } : {},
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

  extra_secret_arns = distinct([
    for s in var.extra_secrets : regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom)
  ])
}

data "aws_region" "current" {}

resource "aws_ecs_cluster" "pools" {
  name = local.cluster_name

  # Always enhanced, regardless of the root container_insights: pool billing
  # reads per-service usage from ECS/ContainerInsights.
  setting {
    name  = "containerInsights"
    value = "enhanced"
  }

  tags = merge({
    Name = local.cluster_name
  }, local.common_tags)
}

resource "aws_cloudwatch_log_group" "brainstore" {
  name              = "/braintrust/${var.deployment_name}/brainstore-pools"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn

  tags = merge({
    Name = "${var.deployment_name}-brainstore-pools-logs"
  }, local.common_tags)
}

# Base task definitions. api-ts registers each pool's own revisions from these
# and reads their exact revisions from BRAINSTORE_ECS_BASE_TASK_DEFINITIONS.
resource "aws_ecs_task_definition" "brainstore_reader" {
  for_each   = local.sizes
  depends_on = [aws_iam_role_policy.task_execution_secrets]

  family                   = "${local.cluster_name}-brainstore-reader-${each.key}"
  requires_compatibilities = ["EC2"]
  # Host networking, like modules/brainstore-ecs: with an IMDS hop limit of 1,
  # Brainstore still reads EC2 metadata and tags for its telemetry, and reaches a
  # host-local Datadog agent on localhost. The CloudFormation pools use bridge,
  # which api-ts's benchmark runner sidecar needs for container links; this
  # module doesn't set BRAINSTORE_BENCHMARK_RUNNER_IMAGE, so no sidecar is added.
  network_mode       = "host"
  execution_role_arn = aws_iam_role.task_execution.arn
  task_role_arn      = var.brainstore_iam_role_arn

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
    memoryReservation = each.value.memory_reservation

    portMappings = [{
      containerPort = local.container_port
      hostPort      = local.container_port
      protocol      = "tcp"
    }]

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

    environment = [
      for name, value in merge(local.base_env_vars, {
        BRAINSTORE_OBJECT_STORE_CACHE_FILE_SIZE = each.value.cache_file_size
      }) : { name = name, value = value }
    ]
    secrets = local.container_secrets

    healthCheck = {
      command     = ["CMD-SHELL", "curl -f http://localhost:${local.container_port}/ || exit 1"]
      interval    = 30
      retries     = 3
      startPeriod = 10
      timeout     = 5
    }

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.brainstore.name
        awslogs-region        = data.aws_region.current.region
        awslogs-stream-prefix = "brainstore"
      }
    }
  }])

  # Running pool services and their own revisions still reference older
  # revisions until the pool sync rolls them, so don't deregister them.
  skip_destroy = true

  tags = merge({
    Name = "${local.cluster_name}-brainstore-reader-${each.key}"
  }, local.common_tags)
}
