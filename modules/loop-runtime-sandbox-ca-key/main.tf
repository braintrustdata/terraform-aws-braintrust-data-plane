locals {
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
}

data "aws_caller_identity" "current" {
  count = var.create_key ? 1 : 0
}

data "aws_partition" "current" {
  count = var.create_key ? 1 : 0
}

resource "aws_kms_key" "sandbox_ca" {
  count               = var.create_key ? 1 : 0
  description         = "Wrapping key for Loop Runtime sandbox certificate authorities"
  enable_key_rotation = true

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = [{
      Sid    = "AllowAccountKeyAdministration"
      Effect = "Allow"
      Principal = {
        AWS = "arn:${data.aws_partition.current[0].partition}:iam::${data.aws_caller_identity.current[0].account_id}:root"
      }
      Action   = "kms:*"
      Resource = "*"
    }]
  })

  lifecycle {
    prevent_destroy = true
  }

  tags = merge({
    Name = "${var.deployment_name}-loop-sandbox-ca"
  }, local.common_tags)
}
