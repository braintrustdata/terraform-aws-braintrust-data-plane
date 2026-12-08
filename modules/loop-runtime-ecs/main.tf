locals {
  function_secret_arn      = var.function_secret_keys_secret_arn == null ? var.function_tools_secret_arn : var.function_secret_keys_secret_arn
  service_token_secret_arn = var.service_token_secret_arn == null ? var.function_tools_secret_arn : var.service_token_secret_arn
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
  # Marks IAM this module owns. Merged last so callers can't override it.
  iam_tags = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })

  nofile_ulimits = [{
    name      = "nofile"
    softLimit = 1048576
    hardLimit = 1048576
  }]

  container_name           = "loop-runtime"
  container_port           = 4001
  egress_gateway_port      = 4002
  service_name             = "${var.deployment_name}-loop-runtime"
  observability_enabled    = var.internal_observability_enabled
  loop_runtime_version_tag = element(reverse(split(":", var.container_image)), 0)
  brainstore_s3_bucket     = var.brainstore_s3_bucket_name
  use_object_store_locks   = var.brainstore_object_store_locks
  # ECS secrets valueFrom: arn:aws:secretsmanager:...:secret:name:json-key:version-stage:version-id
  # Empty json-key and version-stage with a version-id pins the full secret string.
  redis_url_secret_value_from      = "${var.redis_url_secret_arn}:::${var.redis_url_secret_version_id}"
  observability_api_key_value_from = "${var.internal_observability_api_key_secret_arn}:::${var.internal_observability_api_key_secret_version}"

  capacity_metric_namespace = "Braintrust/LoopRuntime"

  # Normalize like modules/brainstore-ec2 so Loop uses the deployment's shared
  # lock prefix (the writers must acquire locks from the same S3 namespace).
  locks_s3_path = trimprefix(var.brainstore_locks_s3_path, "/")

  # Match the API/Brainstore writers' WAL format so the shared realtime WAL stays
  # readable by every writer (same derivation as modules/api-ecs & modules/services).
  brainstore_wal_env = merge(
    var.brainstore_wal_footer_version != "" ? {
      BRAINSTORE_WAL_FOOTER_VERSION = var.brainstore_wal_footer_version
    } : {},
    var.skip_pg_for_brainstore_objects != "" ? {
      SKIP_PG_FOR_BRAINSTORE_OBJECTS = var.skip_pg_for_brainstore_objects
    } : {},
    (var.brainstore_wal_footer_version != "" || var.skip_pg_for_brainstore_objects != "") ? {
      BRAINSTORE_WAL_USE_EFFICIENT_FORMAT = "true"
    } : {},
  )

  datadog_firelens_logs = local.observability_enabled && module.datadog_agent_telemetry.container_logs

  # Plain (non-secret) environment. Secrets (DB/Redis/service-token URLs) are
  # injected via the container `secrets` block below. Sandbox-specific env comes
  # from var.sandbox_env_vars so this module stays sandbox-agnostic.
  core_env = merge(
    {
      BRAINTRUST_LEGACY_IDS              = "true"
      LOOP_RUNTIME_HOST                  = "0.0.0.0"
      LOOP_RUNTIME_PORT                  = tostring(local.container_port)
      LOOP_RUNTIME_LIFECYCLE_LOG         = var.loop_runtime_lifecycle_log
      LOOP_RUNTIME_DRAIN_TIMEOUT_SECONDS = "90"
      LOOP_RUNTIME_REDIS_NAMESPACE       = "loop-runtime:${var.deployment_name}"

      LOOP_RUNTIME_CAPACITY_METRIC_NAMESPACE    = local.capacity_metric_namespace
      LOOP_RUNTIME_CAPACITY_METRIC_CLUSTER_NAME = var.ecs_cluster_name
      LOOP_RUNTIME_CAPACITY_METRIC_SERVICE_NAME = local.service_name

      LOOP_RUNTIME_STATE_DIR             = "/mnt/tmp/loop-runtime"
      ORG_NAME                           = var.org_name
      BRAINTRUST_API_URL                 = var.braintrust_api_url
      LOOP_RUNTIME_AI_PROXY_URL          = var.ai_proxy_url
      LOOP_RUNTIME_BRAINSTORE_READER_URL = var.brainstore_reader_url
      BRAINSTORE_VERBOSE                 = "1"
      BRAINSTORE_INDEX_URI               = "s3://${local.brainstore_s3_bucket}/brainstore/index"
      BRAINSTORE_REALTIME_WAL_URI        = "s3://${local.brainstore_s3_bucket}/brainstore/wal"
      BRAINSTORE_CODE_BUNDLE_URI         = "s3://${var.code_bundle_bucket}"
      BRAINSTORE_CACHE_DIR               = "/mnt/tmp/brainstore"
      BRAINSTORE_CONTROL_PLANE_TELEMETRY = join(",", [var.monitoring_telemetry, "metrics", "traces"])
      BRAINSTORE_DISABLE_STATUS_UPDATES  = var.brainstore_disable_status_updates
      NO_COLOR                           = "1"
      AWS_DEFAULT_REGION                 = data.aws_region.current.region
      AWS_REGION                         = data.aws_region.current.region
    },
    local.use_object_store_locks ? {
      BRAINSTORE_LOCKS_URI = "s3://${local.brainstore_s3_bucket}/${local.locks_s3_path}"
    } : {},
    local.brainstore_wal_env,
    trimspace(var.allowed_org_ids) != "" ? {
      ALLOWED_ORG_IDS = var.allowed_org_ids
    } : {},
    local.observability_enabled ? {
      BRAINSTORE_STATSD_ENDPOINT                   = "127.0.0.1:8125"
      BRAINSTORE_OTLP_HTTP_ENDPOINT                = "http://localhost:4318"
      BRAINSTORE_OTLP_TELEMETRY                    = "metrics,traces"
      BRAINSTORE_ENABLE_OTEL_ENV_RESOURCE_DETECTOR = "true"
      OTEL_RESOURCE_ATTRIBUTES                     = "deployment.environment.name=${var.internal_observability_env_name},env=${var.internal_observability_env_name}"
    } : {},
  )

  sandbox_service_env = var.sandbox_service == null ? {} : {
    LOOP_RUNTIME_ENABLE_SANDBOX_ADMIN               = "true"
    LOOP_RUNTIME_SANDBOX_FORWARD_PROXY_LISTEN       = "0.0.0.0:4002"
    EXO_SANDBOX_PROVIDER                            = "sandbox_service"
    EXO_SANDBOX_IMAGE                               = var.sandbox_service.image
    EXO_SANDBOX_SERVICE_DNS_URL                     = var.sandbox_service.endpoint
    EXO_SANDBOX_SERVICE_IMAGE                       = var.sandbox_service.image
    SANDBOX_SERVICE_TLS_CERT                        = "/etc/sandbox-tls/cert.pem"
    SANDBOX_SERVICE_TLS_KEY                         = "/etc/sandbox-tls/key.pem"
    SANDBOX_SERVICE_TLS_CA                          = "/etc/sandbox-tls/ca_cert.pem"
    LOOP_RUNTIME_SANDBOX_SERVICE_EGRESS_GATEWAY_URL = var.sandbox_service.egress_gateway_url
    LOOP_RUNTIME_SANDBOX_EGRESS_MODE                = "restricted"
    LOOP_RUNTIME_SANDBOX_EKS_CLUSTER                = var.sandbox_service.cluster_name
    LOOP_RUNTIME_SANDBOX_KUBERNETES_API_URL         = var.sandbox_service.kubernetes_api_url
    LOOP_RUNTIME_SANDBOX_KUBERNETES_CA              = var.sandbox_service.kubernetes_ca
  }

  merged_env_vars = merge(
    local.core_env,
    var.sandbox_env_vars,
    local.sandbox_service_env,
    var.extra_env_vars,
    local.observability_enabled ? module.datadog_agent_telemetry.otlp_env_vars : {},
    var.sandbox_ca_kms_key == null ? {} : {
      LOOP_SANDBOX_CA_KMS_KEY = var.sandbox_ca_kms_key.arn
    },
  )

  container_secrets = concat(
    [{
      name      = "BRAINSTORE_LICENSE_KEY"
      valueFrom = "${var.brainstore_license_key_secret_arn}:::${var.brainstore_license_key_secret_version}"
    }],
    [
      { name = "BRAINSTORE_METADATA_URI", valueFrom = var.database_url_secret_arn },
      { name = "BRAINSTORE_WAL_URI", valueFrom = var.database_url_secret_arn },
      { name = "BRAINSTORE_XACT_MANAGER_URI", valueFrom = local.redis_url_secret_value_from },
      { name = "BRAINSTORE_REDIS_URI", valueFrom = local.redis_url_secret_value_from },
      { name = "SERVICE_TOKEN_SECRET_KEY", valueFrom = local.service_token_secret_arn },
      { name = "FUNCTION_SECRET_KEY", valueFrom = local.function_secret_arn },
    ],
    local.use_object_store_locks ? [] : [
      { name = "BRAINSTORE_LOCKS_URI", valueFrom = local.redis_url_secret_value_from },
    ],
  )

  sandbox_tls_init_containers = var.sandbox_service == null ? [] : [{
    name      = "sandbox-tls-init"
    image     = var.container_image
    user      = "0:0"
    essential = false
    entryPoint = ["node", "-e", <<-JS
      const fs = require('fs');
      let bundle;
      try { bundle = JSON.parse(process.env.TLS_BUNDLE); }
      catch { throw new Error('Invalid sandbox TLS bundle'); }
      if (!bundle || typeof bundle !== 'object') {
        throw new Error('Invalid sandbox TLS bundle');
      }
      for (const field of ['cert', 'key', 'ca_cert']) {
        if (typeof bundle[field] !== 'string' || !bundle[field]) {
          throw new Error('Invalid sandbox TLS bundle');
        }
        const path = '/tls/' + field + '.pem';
        fs.writeFileSync(path, bundle[field], { mode: 0o400 });
        fs.chownSync(path, 1000, 1000);
      }
    JS
    ]
    secrets = [{ name = "TLS_BUNDLE", valueFrom = var.sandbox_service.client_tls_secret_arn }]
    mountPoints = [{
      sourceVolume = "sandbox-tls", containerPath = "/tls", readOnly = false
    }]
    environment    = []
    portMappings   = []
    systemControls = []
    volumesFrom    = []
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.service.name
        awslogs-region        = data.aws_region.current.region
        awslogs-stream-prefix = "sandbox-tls-init"
      }
    }
  }]

  app_log_configuration = jsondecode(local.datadog_firelens_logs ? jsonencode({
    logDriver = "awsfirelens"
    options = {
      Name           = "datadog"
      Host           = "http-intake.logs.${var.internal_observability_region}.datadoghq.com"
      TLS            = "on"
      provider       = "ecs"
      dd_service     = "loop-runtime"
      dd_source      = "rust"
      dd_message_key = "message"
      dd_tags        = "env:${var.internal_observability_env_name}"
      compress       = "gzip"
    }
    secretOptions = [
      { name = "apikey", valueFrom = local.observability_api_key_value_from }
    ]
    }) : jsonencode({
    logDriver = "awslogs"
    options = {
      awslogs-group         = aws_cloudwatch_log_group.service.name
      awslogs-region        = data.aws_region.current.region
      awslogs-stream-prefix = "loop-runtime"
    }
  }))

  loop_runtime_container_definition = {
    name        = local.container_name
    image       = var.container_image
    essential   = true
    user        = "1000:1000"
    ulimits     = local.nofile_ulimits
    stopTimeout = 120
    linuxParameters = {
      initProcessEnabled = true
      capabilities = {
        # AWS stores drop=["ALL"] as {add=[], drop=["ALL"]}. Omitting add makes
        # container_definitions never match state, so every plan ForceNew-replaces
        # the task definition (and rolls Loop on unrelated gateway releases).
        add  = []
        drop = ["ALL"]
      }
    }
    portMappings = [
      {
        containerPort = local.container_port
        hostPort      = local.container_port
        protocol      = "tcp"
      },
      {
        containerPort = local.egress_gateway_port
        hostPort      = local.egress_gateway_port
        protocol      = "tcp"
      },
    ]
    environment = [
      for key in sort(keys(local.merged_env_vars)) : {
        name  = key
        value = local.merged_env_vars[key]
      }
    ]
    secrets = local.container_secrets
    dependsOn = concat([
      for dep in [
        { containerName = "log-router", condition = "START" },
        { containerName = "datadog-agent", condition = "START" },
      ] : dep if local.observability_enabled && (dep.containerName != "log-router" || local.datadog_firelens_logs)
    ], var.sandbox_service == null ? [] : [{ containerName = "sandbox-tls-init", condition = "SUCCESS" }])
    healthCheck = {
      command     = ["CMD-SHELL", "curl -f http://localhost:${local.container_port}/health/liveness || exit 1"]
      interval    = 30
      retries     = 3
      startPeriod = 10
      timeout     = 5
    }
    logConfiguration = local.app_log_configuration
    mountPoints      = var.sandbox_service == null ? [] : [{ sourceVolume = "sandbox-tls", containerPath = "/etc/sandbox-tls", readOnly = true }]
    systemControls   = []
    volumesFrom      = []
  }

  observability_sidecars = [
    for sidecar in [
      {
        name           = "log-router"
        essential      = true
        image          = "public.ecr.aws/aws-observability/aws-for-fluent-bit:3.5.3"
        user           = "0"
        environment    = []
        mountPoints    = []
        portMappings   = []
        systemControls = []
        volumesFrom    = []
        firelensConfiguration = {
          type = "fluentbit"
          options = {
            enable-ecs-log-metadata = "true"
            config-file-type        = "file"
            config-file-value       = "/fluent-bit/configs/parse-json.conf"
          }
        }
        logConfiguration = {
          logDriver = "awslogs"
          options = {
            awslogs-group         = aws_cloudwatch_log_group.service.name
            awslogs-region        = data.aws_region.current.region
            awslogs-stream-prefix = "log-router"
          }
        }
        memoryReservation = 50
      },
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
          { name = "ECS_FARGATE", value = "true" },
          { name = "DD_SITE", value = "${var.internal_observability_region}.datadoghq.com" },
          { name = "DD_ENV", value = var.internal_observability_env_name },
          { name = "DD_SERVICE", value = "loop-runtime" },
          { name = "DD_VERSION", value = local.loop_runtime_version_tag },
          { name = "DD_PROCESS_AGENT_ENABLED", value = "true" },
          { name = "DD_OTLP_CONFIG_RECEIVER_PROTOCOLS_HTTP_ENDPOINT", value = "0.0.0.0:4318" },
        ]
        secrets = [
          { name = "DD_API_KEY", valueFrom = local.observability_api_key_value_from }
        ]
        healthCheck = {
          command     = ["CMD-SHELL", "agent health"]
          interval    = 30
          retries     = 3
          startPeriod = 15
          timeout     = 5
        }
      }
    ] : sidecar if local.observability_enabled && (sidecar.name != "log-router" || local.datadog_firelens_logs)
  ]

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

module "datadog_agent_telemetry" {
  source = "../datadog-agent-telemetry"

  env_vars = merge(local.core_env, var.sandbox_env_vars, var.extra_env_vars)
}

data "aws_region" "current" {}

data "aws_iam_policy_document" "ecs_task_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_cloudwatch_log_group" "service" {
  name              = "/ecs/${var.deployment_name}/loop-runtime"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn

  tags = merge({
    Name = "${var.deployment_name}-loop-runtime-logs"
  }, local.common_tags)
}

resource "aws_security_group" "task" {
  name        = "${var.deployment_name}-loop-runtime-task"
  description = "Security group for Loop runtime ECS tasks"
  vpc_id      = var.vpc_id
  tags = merge({
    Name = "${var.deployment_name}-loop-runtime-task"
  }, local.common_tags)
}

resource "aws_security_group_rule" "task_ingress_from_alb" {
  type                     = "ingress"
  from_port                = local.container_port
  to_port                  = local.container_port
  protocol                 = "tcp"
  source_security_group_id = var.alb_security_group_id
  description              = "Allow inbound traffic from Loop runtime ALB to tasks"
  security_group_id        = aws_security_group.task.id
}

# Each map key is one rule. The caller uses a different key per security group
# so a backend switch destroys the old rule, which still references the
# retiring group, before that group can be deleted. An in-place change of
# referenced_security_group_id has no such edge and the delete fails with
# DependencyViolation. The key must be known during planning; a security group
# id is not, because the replacement group does not exist yet.
resource "aws_vpc_security_group_ingress_rule" "task_from_sandbox_egress_gateway" {
  for_each = var.sandbox_egress_gateway_authorized_security_groups

  security_group_id            = aws_security_group.task.id
  referenced_security_group_id = each.value
  from_port                    = local.egress_gateway_port
  to_port                      = local.egress_gateway_port
  ip_protocol                  = "tcp"
  description                  = "Allow sandbox egress traffic from ${each.key}."
  tags                         = local.common_tags
}

resource "aws_vpc_security_group_ingress_rule" "task_ingress_from_authorized_security_groups" {
  for_each = var.authorized_security_groups

  security_group_id            = aws_security_group.task.id
  referenced_security_group_id = each.value
  from_port                    = local.container_port
  to_port                      = local.container_port
  ip_protocol                  = "tcp"
  description                  = "Allow inbound traffic from ${each.key}."
  tags                         = local.common_tags
}

resource "aws_security_group_rule" "task_egress_all" {
  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
  description       = "Allow all outbound traffic from Loop runtime ECS tasks"
  security_group_id = aws_security_group.task.id
}

# --- Task execution role (pulls secrets at container start) ---
resource "aws_iam_role" "task_execution" {
  name                 = "${var.deployment_name}-loop-runtime-task-exec"
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = "${var.deployment_name}-loop-runtime-task-exec"
  }, local.iam_tags)
}

resource "aws_iam_role_policy_attachment" "task_execution_default" {
  role       = aws_iam_role.task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "task_execution_secrets" {
  name = "${var.deployment_name}-loop-runtime-task-exec-secrets"
  role = aws_iam_role.task_execution.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["secretsmanager:GetSecretValue"]
        Resource = concat(
          [
            var.database_url_secret_arn,
            var.function_tools_secret_arn,
            var.redis_url_secret_arn,
          ],
          compact([var.function_secret_keys_secret_arn, var.service_token_secret_arn]),
          local.observability_enabled ? [var.internal_observability_api_key_secret_arn] : [],
          [var.brainstore_license_key_secret_arn],
          var.sandbox_service == null ? [] : [var.sandbox_service.client_tls_secret_arn],
        )
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = concat([var.kms_key_arn], var.brainstore_license_key_kms_key_arn == null ? [] : [var.brainstore_license_key_kms_key_arn])
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

# --- Dedicated task role (no secretsmanager access: no secrets in sandbox) ---
resource "aws_iam_role" "task" {
  name                 = "${var.deployment_name}-loop-runtime-task"
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = "${var.deployment_name}-loop-runtime-task"
  }, local.iam_tags)

  lifecycle {
    precondition {
      # Enforce the no-secrets-in-sandbox posture: the injected sandbox policy
      # must never grant Secrets Manager reads to the task role.
      condition     = !strcontains(lower(var.additional_task_role_policy_json), "secretsmanager")
      error_message = "additional_task_role_policy_json must not grant Secrets Manager access to the Loop runtime task role."
    }
  }
}

resource "aws_iam_role_policy" "brainstore_s3_access" {
  name = "LoopRuntimeBrainstoreS3Access"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:DeleteObjectVersion"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/active-writes/*/usage_events:*/*"]
        },
        {
          Effect   = "Allow"
          Action   = ["s3:PutObject"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/object-store-objects/*"]
        },
        {
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/recently-updated/*"]
        },
        {
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/wal_token/*"]
        },
        {
          Effect   = "Allow"
          Action   = ["s3:GetObject"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/flags/wal_token_fully_migrated"]
        },
        {
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = [var.brainstore_s3_bucket_arn]
          Condition = {
            StringLike = {
              "s3:prefix" = [
                "brainstore/wal/recently-updated/*",
                "brainstore/wal/wal_token/*",
                "brainstore/wal/flags/wal_token_fully_migrated",
              ]
            }
          }
        },
      ],
      [
        for stmt in [
          {
            Effect   = "Allow"
            Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:DeleteObjectVersion"]
            Resource = ["${var.brainstore_s3_bucket_arn}/${local.locks_s3_path}/*"]
          },
          {
            Effect   = "Allow"
            Action   = ["s3:ListBucket"]
            Resource = [var.brainstore_s3_bucket_arn]
            Condition = {
              StringLike = { "s3:prefix" = ["${local.locks_s3_path}/*"] }
            }
          },
        ] : stmt if local.use_object_store_locks
      ],
    )
  })
}

resource "aws_iam_role_policy" "code_bundle_access" {
  name = "LoopRuntimeCodeBundleAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = ["${var.code_bundle_bucket_arn}/exo/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:DeleteObject"]
        Resource = ["${var.code_bundle_bucket_arn}/exo/sandbox-tls-authorities/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [var.code_bundle_bucket_arn]
        Condition = {
          StringLike = { "s3:prefix" = ["exo", "exo/*"] }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "sandbox_ca_kms_access" {
  count = var.sandbox_ca_kms_key == null ? 0 : 1
  name  = "LoopRuntimeSandboxCaKmsAccess"
  role  = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["kms:GenerateDataKey", "kms:Decrypt"]
      Resource = var.sandbox_ca_kms_key.arn
      Condition = {
        Null = { "kms:EncryptionContext:braintrust-sandbox-ca" = "false" }
      }
    }]
  })
}

# The code-bundle bucket is encrypted with kms_key_arn. The Brainstore bucket
# is encrypted with kms_key_arn when module-owned, or with
# brainstore_s3_bucket_kms_key_arn when a caller provides an SSE-KMS bucket.
# SSE-KMS reads/writes need key access in addition to the S3 grants above.
resource "aws_iam_role_policy" "kms_access" {
  name = "LoopRuntimeKmsAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
      Resource = var.brainstore_s3_bucket_kms_key_arn != null ? [
        var.kms_key_arn,
        var.brainstore_s3_bucket_kms_key_arn,
      ] : [var.kms_key_arn]
      Condition = {
        StringEquals = {
          "kms:ViaService" = "s3.${data.aws_region.current.region}.amazonaws.com"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "cloudwatch_metrics_access" {
  name = "LoopRuntimeCloudWatchMetricsAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "cloudwatch:PutMetricData", Resource = "*" }]
  })
}

resource "aws_iam_role_policy" "ec2_tags_read_access" {
  name = "LoopRuntimeEC2TagsReadAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "ec2:DescribeTags", Resource = "*" }]
  })
}

resource "aws_iam_role_policy" "ecs_tags_read_access" {
  name = "LoopRuntimeECSResourceTagsReadAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "ecs:ListTagsForResource", Resource = "*" }]
  })
}

# ECS Exec needs SSM messages channels on the task role; only granted when Exec is enabled.
resource "aws_iam_role_policy" "execute_command" {
  count = var.enable_execute_command ? 1 : 0

  name = "LoopRuntimeExecuteCommand"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
      ]
      Resource = "*"
    }]
  })
}

# Sandbox-supplied IAM (MicroVM lifecycle, network connectors, optional PassRole).
resource "aws_iam_role_policy" "sandbox" {
  count  = var.sandbox_service == null ? 1 : 0
  name   = "LoopRuntimeSandbox"
  role   = aws_iam_role.task.id
  policy = var.additional_task_role_policy_json
}

resource "aws_ecs_task_definition" "loop_runtime" {
  depends_on = [aws_iam_role_policy.task_execution_secrets, aws_iam_role_policy.sandbox_ca_kms_access]

  family                   = "${var.deployment_name}-loop-runtime"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = tostring(var.cpu)
  memory                   = tostring(var.memory)
  execution_role_arn       = aws_iam_role.task_execution.arn
  task_role_arn            = var.sandbox_service == null ? aws_iam_role.task.arn : aws_eks_access_entry.sandbox_worker_nodes[0].principal_arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = var.cpu_architecture
  }

  dynamic "ephemeral_storage" {
    for_each = var.ephemeral_storage_gib == null ? [] : [var.ephemeral_storage_gib]
    content {
      size_in_gib = ephemeral_storage.value
    }
  }

  dynamic "volume" {
    for_each = var.sandbox_service == null ? [] : ["sandbox-tls"]
    content {
      name = volume.value
    }
  }
  container_definitions = jsonencode(concat([local.loop_runtime_container_definition], local.sandbox_tls_init_containers, local.observability_sidecars))

  tags = merge({
    Name = "${var.deployment_name}-loop-runtime"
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

resource "terraform_data" "loop_runtime_http_listener" {
  input = var.loop_runtime_http_listener_arn
}

resource "aws_ecs_service" "loop_runtime" {
  name                              = local.service_name
  cluster                           = var.ecs_cluster_arn
  task_definition                   = aws_ecs_task_definition.loop_runtime.arn
  desired_count                     = var.min_capacity
  launch_type                       = "FARGATE"
  enable_execute_command            = var.enable_execute_command
  health_check_grace_period_seconds = 60
  wait_for_steady_state             = true

  # Instant rollback on first deploy otherwise. Must be off (same as api-ecs/gateway-ecs).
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

  dynamic "load_balancer" {
    for_each = var.sandbox_egress_gateway_target_group_arns

    content {
      target_group_arn = load_balancer.value
      container_name   = local.container_name
      container_port   = local.egress_gateway_port
    }
  }

  depends_on = [
    terraform_data.loop_runtime_http_listener,
    aws_vpc_security_group_ingress_rule.task_ingress_from_authorized_security_groups,
  ]

  lifecycle {
    ignore_changes = [desired_count]
  }

  tags = merge({
    Name = "${var.deployment_name}-loop-runtime"
  }, local.common_tags)
}

resource "aws_eks_access_entry" "sandbox_worker_nodes" {
  count             = var.sandbox_service == null ? 0 : 1
  cluster_name      = var.sandbox_service.cluster_name
  principal_arn     = aws_iam_role.task.arn
  kubernetes_groups = ["braintrust:sandbox-worker-node-readers"]
  type              = "STANDARD"
  tags              = local.common_tags
}
