variable "deployment_name" {
  type = string
}

variable "gateway_role_arn" {
  description = "Task or pod role used by the Gateway."
  type        = string
}

variable "custom_tags" {
  type    = map(string)
  default = {}
}

locals {
  common_tags = merge(var.custom_tags, { BraintrustDeploymentName = var.deployment_name })
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

# Grant the task directly on the new key. This also works for a separately
# managed role without feeding a generated ARN back into the IAM inputs hash.
resource "aws_kms_key" "gateway_usage" {
  description              = "${var.deployment_name} Gateway usage credentials"
  key_usage                = "SIGN_VERIFY"
  customer_master_key_spec = "RSA_2048"
  tags                     = local.common_tags

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowAccountKeyAdministration"
        Effect    = "Allow"
        Principal = { AWS = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "AllowSignUsageCredentials"
        Effect    = "Allow"
        Principal = { AWS = var.gateway_role_arn }
        Action    = "kms:Sign"
        Resource  = "*"
        Condition = { StringEquals = { "kms:SigningAlgorithm" = "RSASSA_PKCS1_V1_5_SHA_256" } }
      }
    ]
  })
}

data "aws_kms_public_key" "gateway_usage" {
  key_id = aws_kms_key.gateway_usage.arn
}

output "key_arn" {
  value = aws_kms_key.gateway_usage.arn
}

output "public_key" {
  value = data.aws_kms_public_key.gateway_usage.public_key
}
