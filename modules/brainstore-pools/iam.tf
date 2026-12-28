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

# --- Pool host instance profile ---
# The hosts and the reader tasks share the Brainstore EC2 role, as the
# CloudFormation pools and modules/brainstore-ecs do, so its guardrails, data
# access, SSM, export and additional policies cover the pools too.
resource "aws_iam_instance_profile" "pool_host" {
  name = "${var.deployment_name}-brainstore-pool-host"
  role = var.brainstore_iam_role_name
  tags = local.iam_tags
}

# --- Task execution role (pulls secrets and writes logs at container start) ---
resource "aws_iam_role" "task_execution" {
  name                 = "${var.deployment_name}-brainstore-pools-task-exec"
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = "${var.deployment_name}-brainstore-pools-task-exec"
  }, local.iam_tags)
}

resource "aws_iam_role_policy_attachment" "task_execution_default" {
  role       = aws_iam_role.task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "task_execution_secrets" {
  name = "${var.deployment_name}-brainstore-pools-task-exec-secrets"
  role = aws_iam_role.task_execution.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowReadSecrets"
        Effect = "Allow"
        Action = ["secretsmanager:GetSecretValue"]
        Resource = distinct(concat(
          [
            var.database_url_secret_arn,
            var.redis_url_secret_arn,
            var.function_secret_arn,
            var.service_token_secret_arn,
            var.license_key_secret_arn,
          ],
          var.custom_ca_bundle_secret_arn == null ? [] : [var.custom_ca_bundle_secret_arn],
          local.extra_secret_arns,
        ))
      },
      {
        Sid    = "AllowKMSDecryptForSecretsManager"
        Effect = "Allow"
        Action = ["kms:Decrypt"]
        Resource = concat(
          [var.kms_key_arn],
          var.license_key_kms_key_arn == null ? [] : [var.license_key_kms_key_arn],
          var.custom_ca_bundle_kms_key_arn == null ? [] : [var.custom_ca_bundle_kms_key_arn],
        )
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}
