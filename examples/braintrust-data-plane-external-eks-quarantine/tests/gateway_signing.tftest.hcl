mock_provider "aws" {
  mock_data "aws_eks_cluster" {
    override_during = plan
    defaults = {
      arn                   = "arn:aws:eks:us-east-1:123456789012:cluster/test-eks"
      endpoint              = "https://test-eks.example.com"
      certificate_authority = [{ data = "" }]
    }
  }

  mock_resource "aws_kms_key" {
    defaults = {
      arn    = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001"
      key_id = "00000000-0000-4000-8000-000000000001"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/braintrust-gateway-signing-test" }
  }
}

mock_provider "kubernetes" {
  alias = "gateway_signing"
}

override_module {
  target = module.braintrust-data-plane
}

variables {
  eks_kubeconfig_path = "~/.kube/braintrust-test"
}

run "initial_apply_can_run_before_eks_exists" {
  command = plan

  variables {
    eks_kubeconfig_path = null
  }

  assert {
    condition     = length(data.aws_eks_cluster.gateway_signing) == 0 && length(module.eks_gateway_signing) == 0
    error_message = "The initial AWS infrastructure apply must work before the EKS cluster exists."
  }
}

run "cluster_setup_provisions_gateway_signing" {
  command = apply

  variables {
    existing_eks_cluster_arn = "arn:aws:eks:us-east-1:123456789012:cluster/test-eks"
    eks_namespace            = "data-plane"
  }

  assert {
    condition     = data.aws_eks_cluster.gateway_signing[0].name == "test-eks" && local.eks_namespace == "data-plane" && length(module.eks_gateway_signing) == 1
    error_message = "Cluster setup must provision signing for the configured EKS deployment."
  }
}

run "remove_signing_while_keeping_cluster_connection" {
  command = apply

  assert {
    condition     = length(data.aws_eks_cluster.gateway_signing) == 0 && length(module.eks_gateway_signing) == 0 && var.eks_kubeconfig_path == "~/.kube/braintrust-test"
    error_message = "Clearing the cluster ARN must remove signing while keeping the Kubernetes connection configured."
  }
}

run "rejects_a_cluster_from_a_different_account" {
  command = plan

  variables {
    existing_eks_cluster_arn = "arn:aws:eks:us-east-1:999999999999:cluster/test-eks"
  }

  expect_failures = [data.aws_eks_cluster.gateway_signing]
}

run "requires_a_kubeconfig_when_enabling_signing" {
  command = plan

  variables {
    existing_eks_cluster_arn = "arn:aws:eks:us-east-1:123456789012:cluster/test-eks"
    eks_kubeconfig_path      = null
  }

  expect_failures = [var.eks_kubeconfig_path]
}
