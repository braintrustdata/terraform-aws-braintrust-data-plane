data "aws_iam_policy_document" "ecs_task_assume_role" {
  statement {
    sid     = "AllowECSTasksAssumeRole"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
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
        Sid    = "AllowReadSecrets"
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
          local.extra_secret_arns,
        )
      },
      {
        Sid      = "AllowKMSDecryptForSecretsManager"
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
          Sid    = "AllowManageEventWALMarkers"
          Effect = "Allow"
          Action = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:DeleteObjectVersion"]
          Resource = [
            "${var.brainstore_s3_bucket_arn}/brainstore/wal/active-writes/*/usage_events:*/*",
            "${var.brainstore_s3_bucket_arn}/brainstore/wal/active-writes/*/agent_events:*/*",
          ]
        },
        {
          Sid      = "AllowWriteBrainstoreWALObjects"
          Effect   = "Allow"
          Action   = ["s3:PutObject"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/object-store-objects/*"]
        },
        {
          Sid      = "AllowReadWriteBrainstoreRecentlyUpdated"
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/recently-updated/*"]
        },
        {
          Sid      = "AllowReadWriteBrainstoreWALTokens"
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject"]
          Resource = ["${var.brainstore_s3_bucket_arn}/brainstore/wal/wal_token/*"]
        },
        {
          Sid    = "AllowReadBrainstoreWALMigrationFlags"
          Effect = "Allow"
          Action = ["s3:GetObject"]
          Resource = [
            "${var.brainstore_s3_bucket_arn}/brainstore/wal/flags/wal_token_fully_migrated",
            "${var.brainstore_s3_bucket_arn}/brainstore/wal/flags/wal_markers_retired",
          ]
        },
        {
          Sid      = "AllowListBrainstoreWALPrefixes"
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = [var.brainstore_s3_bucket_arn]
          Condition = {
            StringLike = {
              "s3:prefix" = [
                "brainstore/wal/recently-updated/*",
                "brainstore/wal/wal_token/*",
                "brainstore/wal/flags/wal_token_fully_migrated",
                "brainstore/wal/flags/wal_markers_retired",
              ]
            }
          }
        },
      ],
      [
        for stmt in [
          {
            Sid      = "AllowManageBrainstoreLocks"
            Effect   = "Allow"
            Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:DeleteObjectVersion"]
            Resource = ["${var.brainstore_s3_bucket_arn}/${local.locks_s3_path}/*"]
          },
          {
            Sid      = "AllowListBrainstoreLocks"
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
    Statement = concat(
      [
        {
          Sid      = "AllowReadWriteCodeBundleExo"
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject"]
          Resource = ["${var.code_bundle_bucket_arn}/exo/*"]
        },
      ],
      # Only a runtime with a sandbox CA key stores CAs it later cleans up.
      var.sandbox_ca_kms_key == null ? [] : [
        {
          Sid      = "AllowDeleteSandboxCaObjects"
          Effect   = "Allow"
          Action   = ["s3:DeleteObject"]
          Resource = ["${var.code_bundle_bucket_arn}/exo/sandbox-tls-authorities/*"]
        },
      ],
      [
        {
          Sid      = "AllowListCodeBundleExo"
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = [var.code_bundle_bucket_arn]
          Condition = {
            StringLike = { "s3:prefix" = ["exo", "exo/*"] }
          }
        },
      ],
    )
  })
}

# The code-bundle bucket is encrypted with kms_key_arn, or with
# code_bundle_s3_bucket_kms_key_arn when a caller provides an SSE-KMS bucket
# in this deployment's region. The Brainstore bucket is encrypted with
# kms_key_arn when module-owned, or with brainstore_s3_bucket_kms_key_arn
# when a caller provides an SSE-KMS bucket. SSE-KMS reads and writes need
# key access in addition to the S3 grants above.
resource "aws_iam_role_policy" "kms_access" {
  name = "LoopRuntimeKmsAccess"
  role = aws_iam_role.task.id

  lifecycle {
    # try() covers Terraform 1.10 and 1.11, which evaluate both sides of || and &&.
    precondition {
      condition = var.code_bundle_s3_bucket_kms_key_arn == null || try(
        can(regex("^arn:aws[a-zA-Z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-zA-Z-]+$", var.code_bundle_s3_bucket_kms_key_arn)) && split(":", var.code_bundle_s3_bucket_kms_key_arn)[3] == data.aws_region.current.region,
        false
      )
      error_message = "code_bundle_s3_bucket_kms_key_arn must be a KMS key in this deployment's region. The code bundle bucket must be in that region too, because Lambda creates quarantine functions from it."
    }
  }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "AllowKMSUseForS3"
      Effect = "Allow"
      Action = ["kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
      Resource = concat(
        var.brainstore_s3_bucket_kms_key_arn != null ? [var.kms_key_arn, var.brainstore_s3_bucket_kms_key_arn] : [var.kms_key_arn],
        var.code_bundle_s3_bucket_kms_key_arn != null ? [var.code_bundle_s3_bucket_kms_key_arn] : [],
      )
      Condition = {
        StringEquals = {
          "kms:ViaService" = "s3.${data.aws_region.current.region}.amazonaws.com"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "sandbox_ca_kms_access" {
  count = var.sandbox_ca_kms_key == null ? 0 : 1
  name  = "LoopRuntimeSandboxCaKmsAccess"
  role  = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "AllowUseSandboxCaKey"
      Effect   = "Allow"
      Action   = ["kms:GenerateDataKey", "kms:Decrypt"]
      Resource = var.sandbox_ca_kms_key.arn
      Condition = {
        Null = { "kms:EncryptionContext:braintrust-sandbox-ca" = "false" }
      }
    }]
  })
}

resource "aws_iam_role_policy" "cloudwatch_metrics_access" {
  name = "LoopRuntimeCloudWatchMetricsAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Sid = "AllowPutMetricData", Effect = "Allow", Action = "cloudwatch:PutMetricData", Resource = "*" }]
  })
}

resource "aws_iam_role_policy" "ec2_tags_read_access" {
  name = "LoopRuntimeEC2TagsReadAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Sid = "AllowDescribeEC2Tags", Effect = "Allow", Action = "ec2:DescribeTags", Resource = "*" }]
  })
}

resource "aws_iam_role_policy" "ecs_tags_read_access" {
  name = "LoopRuntimeECSResourceTagsReadAccess"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Sid = "AllowListECSTags", Effect = "Allow", Action = "ecs:ListTagsForResource", Resource = "*" }]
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
      Sid    = "AllowECSExec"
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
# Its lifetime follows the MicroVM infrastructure, not the selected backend: while
# Loop switches to Sandbox Service, old tasks and a circuit-breaker rollback still
# use this role to reach MicroVMs.
resource "aws_iam_role_policy" "sandbox" {
  count  = coalesce(var.create_sandbox_task_role_policy, var.sandbox_service == null) ? 1 : 0
  name   = "LoopRuntimeSandbox"
  role   = aws_iam_role.task.id
  policy = var.additional_task_role_policy_json
}
