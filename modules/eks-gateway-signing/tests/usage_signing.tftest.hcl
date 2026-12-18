mock_provider "aws" {
  mock_resource "aws_kms_key" {
    defaults = {
      arn    = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001"
      key_id = "00000000-0000-4000-8000-000000000001"
    }
  }

  mock_data "aws_kms_public_key" {
    defaults = { public_key = "test-public-key" }
  }

  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/braintrust-gateway-signing-test" }
  }
}

mock_provider "kubernetes" {}

run "configures_usage_signing_for_the_helm_workloads" {
  command = apply

  variables {
    deployment_name              = "bt-test"
    eks_cluster_arn              = "arn:aws:eks:us-east-1:123456789012:cluster/test-eks"
    namespace                    = "test-namespace"
    gateway_service_account_name = "test-gateway"
  }

  assert {
    condition = (
      aws_eks_pod_identity_association.gateway.role_arn == aws_iam_role.gateway.arn
      && aws_eks_pod_identity_association.gateway.cluster_name == "test-eks"
      && aws_eks_pod_identity_association.gateway.region == "us-east-1"
      && aws_eks_pod_identity_association.gateway.namespace == var.namespace
      && aws_eks_pod_identity_association.gateway.service_account == var.gateway_service_account_name
      && jsondecode(aws_iam_role.gateway.assume_role_policy).Statement[0].Condition.StringEquals == {
        "aws:RequestTag/eks-cluster-arn"            = var.eks_cluster_arn
        "aws:RequestTag/kubernetes-namespace"       = var.namespace
        "aws:RequestTag/kubernetes-service-account" = var.gateway_service_account_name
      }
    )
    error_message = "The signing role must be bound to the intended Gateway service account, namespace, and cluster."
  }

  assert {
    condition = (
      aws_kms_key.gateway_usage.key_usage == "SIGN_VERIFY"
      && aws_kms_key.gateway_usage.tags.BraintrustDeploymentName == var.deployment_name
      && aws_kms_key.gateway_usage.customer_master_key_spec == "RSA_2048"
      && jsondecode(aws_iam_role_policy.gateway_usage_signing.policy).Statement[0].Action == "kms:Sign"
      && jsondecode(aws_iam_role_policy.gateway_usage_signing.policy).Statement[0].Resource == aws_kms_key.gateway_usage.arn
      && kubernetes_secret_v1.gateway_usage.metadata[0].name == "braintrust-gateway-usage"
      && kubernetes_secret_v1.gateway_usage.metadata[0].namespace == var.namespace
      && kubernetes_secret_v1.gateway_usage.data["GATEWAY_USAGE_SIGNING_KEY_ARN"] == aws_kms_key.gateway_usage.arn
      && kubernetes_secret_v1.gateway_usage.data["GATEWAY_USAGE_SIGNING_PUBLIC_KEY"] == data.aws_kms_public_key.gateway_usage.public_key
    )
    error_message = "The signer must have access to the same key that the Helm Secret configures."
  }
}
