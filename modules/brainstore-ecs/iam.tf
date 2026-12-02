data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "ecs_task_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# --- Host (ECS container instance) role ---
resource "aws_iam_role" "host" {
  name                 = "${local.name}-host"
  assume_role_policy   = data.aws_iam_policy_document.ec2_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = "${local.name}-host"
  }, local.iam_tags)
}

resource "aws_iam_role_policy_attachment" "host_ecs" {
  role       = aws_iam_role.host.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_role_policy_attachment" "host_ssm" {
  count      = var.enable_ssm ? 1 : 0
  role       = aws_iam_role.host.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "host_additional_policy" {
  count      = length(var.additional_policy_arns)
  role       = aws_iam_role.host.name
  policy_arn = var.additional_policy_arns[count.index]
}

resource "aws_iam_instance_profile" "host" {
  name = "${local.name}-host"
  role = aws_iam_role.host.name
  tags = local.iam_tags
}

# --- Task execution role (pulls secrets and writes logs at container start) ---
resource "aws_iam_role" "task_execution" {
  name                 = "${local.name}-exec"
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = "${local.name}-exec"
  }, local.iam_tags)
}

resource "aws_iam_role_policy_attachment" "task_execution_default" {
  role       = aws_iam_role.task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "task_execution_secrets" {
  name = "${local.name}-exec-secrets"
  role = aws_iam_role.task_execution.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["secretsmanager:GetSecretValue"]
        Resource = distinct(concat(
          [
            var.database_url_secret_arn,
            var.redis_url_secret_arn,
            var.service_token_secret_arn,
            var.license_key_secret_arn,
          ],
          var.custom_ca_bundle_secret_arn == null ? [] : [var.custom_ca_bundle_secret_arn],
          var.internal_observability_enabled ? [var.internal_observability_api_key_secret_arn] : [],
          local.extra_secret_arns,
        ))
      },
      {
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

# --- Task role (the Brainstore reader itself) ---
# Same data access as the Brainstore EC2 role (modules/services-common/iam-brainstore.tf).
resource "aws_iam_role" "task" {
  name                 = "${local.name}-task"
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags = merge({
    Name = "${local.name}-task"
  }, local.iam_tags)
}

resource "aws_iam_role_policy" "task_s3_access" {
  name = "brainstore-s3-bucket"
  role = aws_iam_role.task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:AbortMultipartUpload",
          "s3:Get*",
          "s3:PutObject*",
          "s3:List*",
          "s3:DeleteObject*"
        ]
        Resource = [
          var.brainstore_s3_bucket_arn,
          "${var.brainstore_s3_bucket_arn}/*",
          var.lambda_responses_s3_bucket_arn,
          "${var.lambda_responses_s3_bucket_arn}/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:ListBucket"
        ]
        Resource = [
          var.code_bundle_s3_bucket_arn,
          "${var.code_bundle_s3_bucket_arn}/*"
        ]
      }
    ]
  })
}

resource "aws_iam_role_policy" "task_kms_access" {
  name = "brainstore-kms"
  role = aws_iam_role.task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey"
        ]
        Resource = var.brainstore_s3_bucket_kms_key_arn != null ? [
          var.kms_key_arn,
          var.brainstore_s3_bucket_kms_key_arn,
        ] : [var.kms_key_arn]
      }
    ]
  })
}

resource "aws_iam_role_policy" "task_export_assume_role" {
  count = var.brainstore_enable_export ? 1 : 0

  name = "export-assume-role"
  role = aws_iam_role.task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action   = "sts:AssumeRole"
        Effect   = "Allow"
        Resource = length(var.s3_export_assume_role_arns) > 0 ? var.s3_export_assume_role_arns : ["*"]
        Condition = {
          StringLike = {
            "sts:ExternalId" = "bt:*"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "task_additional_policy" {
  count      = length(var.additional_policy_arns)
  role       = aws_iam_role.task.name
  policy_arn = var.additional_policy_arns[count.index]
}
