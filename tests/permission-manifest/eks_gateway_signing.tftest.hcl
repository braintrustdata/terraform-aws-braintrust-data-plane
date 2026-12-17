mock_provider "aws" {
  source = "./tests/mocks/aws"
}

mock_provider "kubernetes" {}

run "eks_gateway_usage_signing" {
  command = apply
  module { source = "./modules/eks-gateway-signing" }

  variables {
    deployment_name              = "bt-manifest"
    eks_cluster_arn              = "arn:aws-manifest:eks:us-east-1:123456789012:cluster/bt-manifest"
    namespace                    = "manifest-namespace"
    gateway_service_account_name = "gateway-signing-sa"
  }

  override_resource {
    target = aws_kms_key.gateway_usage
    values = {
      arn    = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000009"
      key_id = "00000000-0000-0000-0000-000000000009"
    }
  }

  override_resource {
    target = aws_iam_role.gateway
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-eks_gateway_signing.gateway"
      id  = "manifest-eks_gateway_signing.gateway"
    }
  }
}
