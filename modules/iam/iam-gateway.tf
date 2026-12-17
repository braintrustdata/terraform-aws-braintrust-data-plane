resource "aws_iam_role" "gateway_task_execution" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  name                 = local.role_names.gateway_task_execution
  path                 = local.role_paths.gateway_task_execution
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = local.role_names.gateway_task_execution
  }, local.iam_tags)

  lifecycle {
    precondition {
      condition = !local.is_managed_call || alltrue([
        for arn in [
          local.kms_key_arn,
          var.created_resources.redis_url_secret_arn,
          local.brainstore_license_key_secret_arn,
          var.internal_observability_enabled ? var.created_resources.internal_observability_api_key_secret_arn : "",
        ] : arn != null
      ])
      error_message = "The gateway execution role needs the KMS key, Redis URL and Brainstore license secret ARNs, and the observability secret ARN when internal_observability_enabled is true. Pass them in created_resources, kms_key_arn or existing_brainstore_license_key_secret."
    }
  }
}

resource "aws_iam_role_policy_attachment" "gateway_task_execution_default" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  role       = aws_iam_role.gateway_task_execution[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "gateway_task_execution_custom_ca_bundle_secret" {
  # Gate on whether the input is set, not on the ARN, which a caller may create in the same apply and so be unknown at plan.
  # That works when the caller builds the ARN from a template with literal text around the reference, because Terraform
  # knows such a string isn't null even while its value is unknown. A direct reference such as
  # aws_secretsmanager_secret.ca.arn isn't known to be non-null, and neither is "${aws_secretsmanager_secret.ca.arn}",
  # which is the same reference. Either fails the plan with Invalid count argument, as on v7. Create that secret in an
  # earlier apply. The signing key gate below tests an object, so it works with a direct reference too.
  count = var.create_iam && local.create_ai_gateway && var.custom_ca_bundle_secret_arn != null ? 1 : 0

  name = "${var.deployment_name}-gateway-task-exec-custom-ca"
  role = aws_iam_role.gateway_task_execution[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid    = "AllowReadCustomCABundleSecret"
          Effect = "Allow"
          Action = [
            "secretsmanager:GetSecretValue",
          ]
          Resource = local.custom_ca_bundle_secret_arn
        }
      ],
      local.custom_ca_bundle_kms_key_arn == null ? [] : [
        {
          Sid    = "AllowKMSDecryptForSecretsManager"
          Effect = "Allow"
          Action = [
            "kms:Decrypt",
          ]
          Resource = local.custom_ca_bundle_kms_key_arn
          Condition = {
            StringEquals = {
              "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
            }
          }
        }
      ],
    )
  })
}

resource "aws_iam_role_policy" "gateway_task_execution_secrets" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  name = "${var.deployment_name}-gateway-task-exec-secrets"
  role = aws_iam_role.gateway_task_execution[0].id

  # Keep the actions in step with local.customer_gateway_task_execution_secrets_policy in scopes.tf.

  policy = local.is_standalone_call ? local.customer_gateway_task_execution_secrets_policy : jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowReadSecrets"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
        ]
        Resource = compact(concat(
          [
            var.internal_observability_enabled ? var.created_resources.internal_observability_api_key_secret_arn : "",
            local.brainstore_license_key_secret_arn,
          ],
          local.ai_gateway_extra_secret_arns,
        ))
      },
      {
        Sid    = "AllowKMSDecryptForSecretsManager"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
        ]
        Resource = concat([local.kms_key_arn], local.brainstore_license_key_kms_key_arn == null ? [] : [local.brainstore_license_key_kms_key_arn])
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "gateway_task_execution_redis_secret" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  name = "${var.deployment_name}-gateway-task-exec-redis-secret"
  role = aws_iam_role.gateway_task_execution[0].id

  # Keep the actions in step with local.customer_gateway_task_execution_redis_secret_policy in scopes.tf.

  policy = local.is_standalone_call ? local.customer_gateway_task_execution_redis_secret_policy : jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowReadRedisURLSecret"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
        ]
        Resource = var.created_resources.redis_url_secret_arn
      },
      {
        Sid    = "AllowKMSDecryptForSecretsManager"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
        ]
        Resource = local.kms_key_arn
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role" "gateway_task" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  name                 = local.role_names.gateway_task
  path                 = local.role_paths.gateway_task
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = local.role_names.gateway_task
  }, local.iam_tags)
}

locals {
  gateway_usage_signing_key_alias = "alias/braintrust/${var.deployment_name}/gateway-usage"
}

resource "aws_kms_key" "gateway_usage" {
  count = (
    var.create_iam && local.create_ai_gateway && var.ai_gateway_usage_signing_key == null
    && (local.is_standalone_call || var.create_gateway_usage_signing_key)
  ) ? 1 : 0

  description              = "Signs Gateway usage credentials for ${var.deployment_name}"
  customer_master_key_spec = "RSA_2048"
  key_usage                = "SIGN_VERIFY"
  deletion_window_in_days  = 30

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowAccountIAMPermissions"
      Effect    = "Allow"
      Principal = { AWS = "arn:${local.partition}:iam::${var.account_id}:root" }
      Action    = "kms:*"
      Resource  = "*"
    }]
  })

  tags = merge(local.common_tags_deployment_name_wins, { Name = "${var.deployment_name}-gateway-usage" })
}

resource "aws_kms_alias" "gateway_usage" {
  count = local.is_standalone_call ? length(aws_kms_key.gateway_usage) : 0

  name          = local.gateway_usage_signing_key_alias
  target_key_id = aws_kms_key.gateway_usage[0].key_id
}

resource "aws_iam_role_policy" "gateway_task_usage_signing" {
  # Gate on whether the key object is set, not on its ARN, which a caller may create in the same apply and so be unknown at plan.
  count = var.create_iam && local.create_ai_gateway && (
    var.ai_gateway_usage_signing_key != null || length(aws_kms_key.gateway_usage) > 0
  ) ? 1 : 0

  name = "GatewayUsageSigning"
  role = aws_iam_role.gateway_task[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "AllowSignUsageCredentials"
      Effect   = "Allow"
      Action   = ["kms:Sign"]
      Resource = var.ai_gateway_usage_signing_key != null ? local.ai_gateway_usage_signing_key_arn : aws_kms_key.gateway_usage[0].arn
      Condition = {
        StringEquals = {
          "kms:SigningAlgorithm" = "RSASSA_PKCS1_V1_5_SHA_256"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "gateway_task_usage_event_wal_markers" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  name = "UsageEventWalMarkers"
  role = aws_iam_role.gateway_task[0].id

  # Keep the actions in step with local.customer_gateway_task_usage_event_wal_markers_policy in scopes.tf.

  policy = local.is_standalone_call ? local.customer_gateway_task_usage_event_wal_markers_policy : jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "AllowManageUsageEventWALMarkers"
      Effect   = "Allow"
      Action   = local.gateway_usage_event_wal_marker_actions
      Resource = ["${local.brainstore_s3_bucket_arn}/brainstore/wal/active-writes/*/usage_events:*/*"]
    }]
  })

  lifecycle {
    precondition {
      condition     = !local.is_managed_call || local.brainstore_s3_bucket_arn != null
      error_message = "The gateway task role needs the Brainstore bucket ARN for usage-event WAL markers. Pass it in created_resources or existing_brainstore_s3_bucket_arn."
    }
  }
}

resource "aws_iam_role_policy" "gateway_task_usage_event_kms_access" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  name = "GatewayUsageEventKmsAccess"
  role = aws_iam_role.gateway_task[0].id

  # Keep the actions in step with local.customer_gateway_task_usage_event_kms_access_policy in scopes.tf.

  policy = local.is_standalone_call ? local.customer_gateway_task_usage_event_kms_access_policy : jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "AllowKMSDataKeysThroughS3"
      Effect   = "Allow"
      Action   = local.gateway_usage_event_kms_actions
      Resource = [local.existing_brainstore_s3_bucket_kms_key_arn != null ? local.existing_brainstore_s3_bucket_kms_key_arn : local.kms_key_arn]
      Condition = {
        StringEquals = {
          "kms:ViaService" = "s3.${data.aws_region.current.region}.amazonaws.com"
        }
      }
    }]
  })
}

data "aws_iam_policy_document" "gateway_task_bedrock_inference" {
  count = var.create_iam && local.create_ai_gateway && length(var.ai_gateway_bedrock_inference_profiles) > 0 ? 1 : 0

  statement {
    sid       = "AllowInvokeBedrockInferenceProfiles"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = keys(var.ai_gateway_bedrock_inference_profiles)
  }

  dynamic "statement" {
    for_each = { for index, profile_arn in sort(keys(var.ai_gateway_bedrock_inference_profiles)) : index => profile_arn }
    iterator = profile
    content {
      sid       = "AllowInvokeModelsThroughInferenceProfile${profile.key}"
      actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
      resources = sort(tolist(var.ai_gateway_bedrock_inference_profiles[profile.value]))

      condition {
        test     = "StringEquals"
        variable = "bedrock:InferenceProfileArn"
        values   = [profile.value]
      }
    }
  }
}

resource "aws_iam_role_policy" "gateway_task_bedrock_inference" {
  count = length(data.aws_iam_policy_document.gateway_task_bedrock_inference)

  name   = "${var.deployment_name}-gateway-bedrock-inference"
  role   = aws_iam_role.gateway_task[0].id
  policy = data.aws_iam_policy_document.gateway_task_bedrock_inference[0].json
}

resource "aws_iam_role_policy" "gateway_task_customer_assume_role" {
  count = var.create_iam && local.create_ai_gateway ? 1 : 0

  name = "${var.deployment_name}-gateway-customer-assume-role"
  role = aws_iam_role.gateway_task[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "AllowAssumeBedrockRole"
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = length(var.ai_gateway_bedrock_assume_role_arns) > 0 ? var.ai_gateway_bedrock_assume_role_arns : ["*"]
        Condition = {
          StringLike = {
            "sts:ExternalId" = "bt:*"
          }
        }
      }
    ]
  })
}
