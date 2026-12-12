# Plan-mode smoke tests for use_deployment_mode_external_eks.
#
# Primary signal: plan succeeds with services/api_ecs/ingress/brainstore skipped.

mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_eks_addon_version" {
    defaults = { version = "v1.2.3-eksbuild.1" }
  }

}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  braintrust_org_name              = "test-org"
  primary_org_name                 = "test-org"
  deployment_name                  = "bt-test"
  brainstore_license_key           = "test-license"
  use_deployment_mode_external_eks = true
  enable_quarantine_vpc            = true
  enable_eks_pod_identity          = true
}

run "external_eks_plans" {
  command = plan

  assert {
    condition     = length(module.gateway_ecs) == 0 && length(module.gateway_alb) == 0
    error_message = "External EKS must leave gateway resources to Helm by default."
  }

  assert {
    condition     = !local.create_ai_gateway
    error_message = "External EKS must not enable Terraform gateway routes by default."
  }

  assert {
    condition     = length(module.services) == 0
    error_message = "external EKS mode should skip the services module"
  }

  assert {
    condition     = length(module.api_ecs) == 0 && !local.create_ecs_api
    error_message = "external EKS mode should skip the api_ecs module"
  }

  assert {
    condition     = length(module.ingress) == 0
    error_message = "external EKS mode should skip the ingress module"
  }

  assert {
    condition     = length(module.brainstore) == 0
    error_message = "external EKS mode should skip the brainstore module"
  }
  assert {
    condition     = length(module.brainstore_deployment) == 0
    error_message = "External EKS must not create an EC2 rollout controller."
  }
  variables {
    function_secret_keys      = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring" }
    service_token_secret_keys = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-keyring" }
  }

  assert {
    condition     = length(data.aws_secretsmanager_secret_version.function_secret_keys) == 0 && length(data.aws_secretsmanager_secret_version.service_token_secret_keys) == 0
    error_message = "External EKS must leave keyring delivery to Helm."
  }
}

run "external_eks_ignores_gateway_flags" {
  command = plan

  variables {
    ai_gateway_min_capacity = 0
  }

  assert {
    condition     = length(module.gateway_ecs) == 0 && length(module.gateway_alb) == 0 && length(local.gateway_env_vars) == 0
    error_message = "External EKS must ignore gateway flags and leave the gateway to Helm."
  }

  assert {
    condition     = length(module.api_ecs) == 0 && !local.create_ecs_api
    error_message = "External EKS must create no API ECS."
  }
}

run "standard_gateway_defaults" {
  command = plan

  variables {
    use_deployment_mode_external_eks = false
  }

  assert {
    condition     = length(module.gateway_ecs) == 1 && local.create_ai_gateway && local.create_ecs_api
    error_message = "Standard deployments must create API ECS and the private gateway."
  }
}

run "accepts_external_eks_with_api_trust_override" {
  command = plan

  variables {
    enable_eks_pod_identity            = false
    override_api_iam_role_trust_policy = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"pods.eks.amazonaws.com\"},\"Action\":[\"sts:AssumeRole\",\"sts:TagSession\"]}]}"
  }

  assert {
    condition     = length(module.api_ecs) == 0
    error_message = "A trust override must satisfy the external-EKS trust requirement."
  }
}

run "managed_eks_uses_existing_dataplane_infrastructure" {
  command = plan

  variables {
    enable_eks_pod_identity = false
    eks_cluster = {
      admin_role_arn = "arn:aws:iam::123456789012:role/deploy"
    }
  }

  override_data {
    target = module.eks_cluster[0].data.aws_ec2_instance_type.nodes["services"]
    values = { supported_architectures = ["arm64"], default_vcpus = 16, memory_size = 65536 }
  }

  override_data {
    target = module.eks_cluster[0].data.aws_ec2_instance_type.nodes["brainstore"]
    values = {
      supported_architectures    = ["arm64"]
      default_vcpus              = 32
      memory_size                = 131072
      instance_storage_supported = true
      instance_disks             = [{ size = 1900, count = 1, type = "ssd" }]
    }
  }

  assert {
    condition     = length(module.eks_cluster) == 1 && length(module.ecs) == 0 && length(module.brainstore) == 0 && length(module.services) == 0
    error_message = "Managed EKS should create its own Kubernetes cluster and reuse the external EKS data plane resources."
  }

  assert {
    condition     = toset(keys(aws_eks_pod_identity_association.data_plane)) == toset(["brainstore", "braintrust-ai-gateway", "braintrust-api"])
    error_message = "The gateway, API and Brainstore must get separate workload identities."
  }

  assert {
    condition     = output.eks_application.namespace == "braintrust" && output.eks_application.ephemeral_storage_gib == 1400
    error_message = "The application handoff must match the cluster namespace and disk sizing."
  }
}

run "external_eks_keeps_caller_cluster" {
  command = plan

  assert {
    condition     = length(module.eks_cluster) == 0 && length(aws_eks_pod_identity_association.data_plane) == 0 && output.eks_application == null
    error_message = "External EKS must continue to leave its cluster and Pod Identity associations to the caller."
  }
}

run "managed_eks_provisions_loop_and_firecracker" {
  command = plan

  variables {
    enable_eks_pod_identity = false
    enable_loop_runtime     = true
    eks_cluster = {
      admin_role_arn = "arn:aws:iam::123456789012:role/deploy"
    }
  }

  override_data {
    target = module.eks_cluster[0].data.aws_ec2_instance_type.nodes["services"]
    values = { supported_architectures = ["arm64"], default_vcpus = 16, memory_size = 65536 }
  }

  override_data {
    target = module.eks_cluster[0].data.aws_ec2_instance_type.nodes["brainstore"]
    values = {
      supported_architectures    = ["arm64"]
      default_vcpus              = 32
      memory_size                = 131072
      instance_storage_supported = true
      instance_disks             = [{ size = 1900, count = 1, type = "ssd" }]
    }
  }

  assert {
    condition = (
      length(module.ecs) == 1 &&
      length(module.api_ecs) == 0 &&
      length(module.loop_runtime_ecs) == 1 &&
      length(module.sandbox_service) == 1 &&
      length(module.eks_loop_ingress) == 1
    )
    error_message = "Managed EKS should provision the AWS Loop and Firecracker runtime next to its Kubernetes API."
  }

  assert {
    condition     = toset(keys(output.eks_application.loop_runtime.node_ports)) == toset(["api", "gateway", "brainstore"])
    error_message = "The app needs the exact ports for Loop Runtime's three private backends."
  }
}

run "caller_managed_eks_has_no_loop_network_wiring" {
  command = plan

  variables {
    enable_loop_runtime = true
  }

  expect_failures = [var.eks_cluster]
}
