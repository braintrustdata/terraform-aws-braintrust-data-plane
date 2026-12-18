locals {
  cluster_name       = split("/", var.eks_cluster_arn)[1]
  cluster_region     = split(":", var.eks_cluster_arn)[3]
  cluster_account_id = split(":", var.eks_cluster_arn)[4]
  partition          = split(":", var.eks_cluster_arn)[1]
  common_tags = {
    BraintrustDeploymentName = var.deployment_name
  }
  iam_tags = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })
}

resource "aws_kms_key" "gateway_usage" {
  region                   = local.cluster_region
  description              = "Signs Gateway usage credentials for ${var.deployment_name}"
  customer_master_key_spec = "RSA_2048"
  key_usage                = "SIGN_VERIFY"
  deletion_window_in_days  = 30
  tags                     = merge(local.common_tags, { Name = "${var.deployment_name}-gateway-usage" })

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowAccountIAMPermissions"
      Effect    = "Allow"
      Principal = { AWS = "arn:${local.partition}:iam::${local.cluster_account_id}:root" }
      Action    = "kms:*"
      Resource  = "*"
    }]
  })
}

data "aws_kms_public_key" "gateway_usage" {
  region = local.cluster_region
  key_id = aws_kms_key.gateway_usage.key_id
}

resource "aws_iam_role" "gateway" {
  name_prefix = "${var.deployment_name}-gateway-signing-"
  tags        = local.iam_tags

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowGatewayPodIdentity"
      Effect    = "Allow"
      Principal = { Service = "pods.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
      Condition = {
        StringEquals = {
          "aws:RequestTag/eks-cluster-arn"            = var.eks_cluster_arn
          "aws:RequestTag/kubernetes-namespace"       = var.namespace
          "aws:RequestTag/kubernetes-service-account" = var.gateway_service_account_name
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "gateway_usage_signing" {
  name = "GatewayUsageSigning"
  role = aws_iam_role.gateway.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "AllowSignUsageCredentials"
      Effect   = "Allow"
      Action   = "kms:Sign"
      Resource = aws_kms_key.gateway_usage.arn
      Condition = {
        StringEquals = { "kms:SigningAlgorithm" = "RSASSA_PKCS1_V1_5_SHA_256" }
      }
    }]
  })
}

resource "aws_eks_pod_identity_association" "gateway" {
  region          = local.cluster_region
  cluster_name    = local.cluster_name
  namespace       = var.namespace
  service_account = var.gateway_service_account_name
  role_arn        = aws_iam_role.gateway.arn
  tags            = local.common_tags
}

resource "kubernetes_secret_v1" "gateway_usage" {
  metadata {
    name      = "braintrust-gateway-usage"
    namespace = aws_eks_pod_identity_association.gateway.namespace
  }

  data = {
    GATEWAY_USAGE_SIGNING_KEY_ARN    = aws_kms_key.gateway_usage.arn
    GATEWAY_USAGE_SIGNING_PUBLIC_KEY = data.aws_kms_public_key.gateway_usage.public_key
  }

  # The Secret allows the Gateway to start using the Pod Identity role.
  depends_on = [aws_iam_role_policy.gateway_usage_signing]
}
