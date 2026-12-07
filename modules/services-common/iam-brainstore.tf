resource "aws_iam_role" "brainstore_role" {
  # This is improperly named with "ec2" but changing it would cause a downtime for current customers
  name = "${var.deployment_name}-brainstore-ec2-role"

  assume_role_policy = var.override_brainstore_iam_role_trust_policy != null ? var.override_brainstore_iam_role_trust_policy : jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = concat(
      # EC2 trust relationship
      [
        {
          Effect = "Allow"
          Principal = {
            Service = "ec2.amazonaws.com"
          }
          Action = "sts:AssumeRole"
        }
      ],
      # ECS task trust relationship (Brainstore on ECS)
      var.enable_brainstore_ecs ? [
        {
          Effect = "Allow"
          Principal = {
            Service = "ecs-tasks.amazonaws.com"
          }
          Action = "sts:AssumeRole"
        }
      ] : [],
      # IRSA trust relationship (cluster ARN is required)
      var.enable_eks_irsa && var.eks_cluster_arn != null ? [
        {
          Effect = "Allow"
          Principal = {
            Federated = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/${replace(local.eks_oidc_issuer_url, "https://", "")}"
          }
          Action = "sts:AssumeRoleWithWebIdentity"
          Condition = {
            StringLike = {
              "${replace(local.eks_oidc_issuer_url, "https://", "")}:sub" = "system:serviceaccount:${var.eks_namespace != null ? var.eks_namespace : "*"}:*"
            }
            StringEquals = {
              "${replace(local.eks_oidc_issuer_url, "https://", "")}:aud" = "sts.amazonaws.com"
            }
          }
        }
      ] : [],
      # EKS Pod Identity trust relationship
      var.enable_eks_pod_identity ? [
        merge(
          {
            Effect = "Allow"
            Principal = {
              Service = "pods.eks.amazonaws.com"
            }
            Action = [
              "sts:AssumeRole",
              "sts:TagSession"
            ]
          },
          # Only include Condition block if at least one EKS restriction is provided
          var.eks_cluster_arn != null || var.eks_namespace != null ? {
            Condition = {
              StringEquals = merge(
                var.eks_cluster_arn != null ? {
                  "aws:RequestTag/eks-cluster-arn" = [var.eks_cluster_arn]
                } : {},
                var.eks_namespace != null ? {
                  "aws:RequestTag/kubernetes-namespace" = [var.eks_namespace]
                } : {}
              )
            }
          } : {}
        )
      ] : []
    )
  })

  permissions_boundary = var.permissions_boundary_arn

  tags = merge({
    Name = "${var.deployment_name}-brainstore-ec2-role"
  }, local.iam_tags)

  lifecycle {
    ignore_changes = [name]
  }
}

resource "aws_iam_role_policy" "brainstore_s3_access" {
  name = "brainstore-s3-bucket"
  role = aws_iam_role.brainstore_role.id

  policy = jsonencode({ # nosemgrep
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

resource "aws_iam_role_policy" "brainstore_secrets_access" {
  name = "secrets-access"
  role = aws_iam_role.brainstore_role.id

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Effect = "Allow"
          Action = "secretsmanager:GetSecretValue"
          Resource = compact(concat(
            [
              var.database_secret_arn,
              aws_secretsmanager_secret.function_tools_secret.arn,
              var.function_secret_arn,
              var.service_token_secret_arn,
              var.brainstore_license_key_secret_arn,
              var.internal_observability_api_key_secret_arn,
            ],
            var.brainstore_custom_ca_bundle_secret_arn == null ? [] : [var.brainstore_custom_ca_bundle_secret_arn],
          ))
        }
      ],
      var.brainstore_license_key_kms_key_arn == null ? [] : [{
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = var.brainstore_license_key_kms_key_arn
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }],
      var.brainstore_custom_ca_bundle_kms_key_arn == null ? [] : [
        {
          Effect   = "Allow"
          Action   = "kms:Decrypt"
          Resource = var.brainstore_custom_ca_bundle_kms_key_arn
          Condition = {
            StringEquals = {
              "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
            }
          }
        }
      ]
    )
  })
}

resource "aws_iam_role_policy" "brainstore_export_assume_role" {
  count = var.brainstore_enable_export ? 1 : 0

  name = "export-assume-role"
  role = aws_iam_role.brainstore_role.id

  policy = jsonencode({ # nosemgrep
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

resource "aws_iam_role_policy" "brainstore_cloudwatch_metrics" {
  name = "cloudwatch-agent-metrics"
  role = aws_iam_role.brainstore_role.id

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect : "Allow",
        Action : ["cloudwatch:PutMetricData"],
        Resource : "*",
        Condition : {
          StringEquals : { "cloudwatch:namespace" : "CWAgent" }
        }
      },
      {
        Effect : "Allow",
        Action : ["ec2:DescribeTags"],
        Resource : "*"
      }
    ]
  })
}

resource "aws_iam_role_policy" "brainstore_cloudwatch_logs_access" {
  name = "cloudwatch-logs-access"
  role = aws_iam_role.brainstore_role.id

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams"
        ]
        Resource = [
          "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/braintrust/${var.deployment_name}/brainstore:*",
          "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/braintrust/${var.deployment_name}/brainstore/*:*"
        ]
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "brainstore_ssm" {
  count      = var.enable_brainstore_ec2_ssm ? 1 : 0
  role       = aws_iam_role.brainstore_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "brainstore_ecs_container_instance" {
  count      = var.enable_brainstore_ecs ? 1 : 0
  role       = aws_iam_role.brainstore_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_role_policy_attachment" "brainstore_additional_policy" {
  count      = length(var.brainstore_additional_policy_arns)
  role       = aws_iam_role.brainstore_role.name
  policy_arn = var.brainstore_additional_policy_arns[count.index]
}

resource "aws_iam_role_policy" "brainstore_kms_policy" {
  name = "${var.deployment_name}-brainstore-kms-policy"
  role = aws_iam_role.brainstore_role.id

  policy = jsonencode({ # nosemgrep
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

resource "aws_iam_role_policy" "brainstore_ssm_parameter_access" {
  name = "brainstore-ssm-parameter-access"
  role = aws_iam_role.brainstore_role.id

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = "ssm:GetParameter"
        Resource = concat(
          [
            "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter/braintrust/${var.deployment_name}/ai-proxy-url",
          ],
          var.enable_ecs ? [
            "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter/braintrust/${var.deployment_name}/ecs-api-url",
          ] : []
        )
      }
    ]
  })
}
