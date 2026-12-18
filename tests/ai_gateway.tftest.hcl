# Plan-mode smoke test for the required AI gateway. Standard deployments always
# use the private gateway.

mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  # Lambda MicroVM sandboxes, as v7 stacks pin them before upgrading. Sandbox
  # Service behavior is covered in sandbox_service_network.tftest.hcl.
  create_sandbox_service      = false
  enable_sandbox_service      = false
  create_loop_runtime_microvm = true
  braintrust_org_name         = "test-org"
  primary_org_name            = "test-org"
  deployment_name             = "bt-test"
  brainstore_license_key      = "test-license"
  enable_quarantine_vpc       = true
}

run "ai_gateway_plans" {
  command = plan

  assert {
    condition     = length(module.gateway_ecs) == 1
    error_message = "The default should create the private gateway_ecs module"
  }

  assert {
    condition     = length(module.ecs) == 1
    error_message = "The default should create the shared ECS cluster"
  }

  assert {
    condition     = contains(keys(local.gateway_env_vars), "GATEWAY_URL")
    error_message = "API services must receive GATEWAY_URL for the private gateway"
  }

  assert {
    condition     = length(module.api_ecs) == 1
    error_message = "standard deployments should still create api_ecs alongside the gateway"
  }

  assert {
    condition     = toset(keys(local.main_vpc_kms_authorized_security_groups)) == toset(["Gateway"])
    error_message = "The default managed KMS endpoint must admit only Gateway tasks."
  }
}

run "api_exec_uses_the_private_kms_endpoint" {
  command = plan

  variables {
    api_ecs_enable_execute_command = true
  }

  override_resource {
    target          = module.services_common.aws_security_group.api
    override_during = plan
    values          = { id = "sg-0abcdef0123456789" }
  }

  assert {
    condition = (
      toset(keys(local.main_vpc_kms_authorized_security_groups)) == toset(["Gateway", "API"]) &&
      local.main_vpc_kms_authorized_security_groups["API"] == "sg-0abcdef0123456789"
    )
    error_message = "API tasks must be able to decrypt their ECS Exec sessions through the managed KMS endpoint."
  }
}

run "all_private_paths" {
  command = plan
  variables {
    enable_loop_runtime                  = true
    use_private_gateway_quarantine_proxy = true
  }
}

run "retains_an_existing_signer_and_adds_trust_for_the_default_key" {
  command = plan

  variables {
    ai_gateway_usage_signing_key  = { arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-4111-8111-111111111111" }
    braintrust_api_extra_env_vars = { GATEWAY_USAGE_SIGNING_PUBLIC_KEY = "existing-public-key" }
  }

  override_resource {
    target          = module.iam.aws_kms_key.gateway_usage[0]
    override_during = plan
    values          = { arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001" }
  }

  override_data {
    target          = data.aws_kms_public_key.gateway_usage[0]
    override_during = plan
    values          = { public_key = "managed-public-key" }
  }

  assert {
    condition = (
      local.gateway_usage_signing_key.arn == var.ai_gateway_usage_signing_key.arn &&
      local.gateway_usage_verifier.managed_public_key == "managed-public-key" &&
      !local.gateway_usage_verifier.uses_managed_signer
    )
    error_message = "The Gateway must keep signing with the existing key while passing the managed public key to the API."
  }
}

run "existing_vpc" {
  command = plan
  variables {
    create_vpc                   = false
    existing_vpc_id              = "vpc-12345678"
    existing_private_subnet_1_id = "subnet-11111111"
    existing_private_subnet_2_id = "subnet-22222222"
    existing_private_subnet_3_id = "subnet-33333333"
    existing_public_subnet_1_id  = "subnet-44444444"
  }
}

run "https_api" {
  command = plan
  variables {
    braintrust_api_alb_certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/test"
    braintrust_api_alb_custom_domain   = "api.internal.example.com"
  }
}

run "external_eks_leaves_gateway_to_helm" {
  command = plan
  variables {
    use_deployment_mode_external_eks = true
    enable_eks_pod_identity          = true
    braintrust_api_url               = "https://api.example.com"
  }

  assert {
    condition     = length(module.gateway_ecs) == 0 && !local.create_ai_gateway
    error_message = "External EKS must leave the gateway to Helm even with an explicit API URL."
  }
}

run "reject_gateway_without_tasks" {
  command = plan
  variables {
    ai_gateway_min_capacity = 0
  }
  expect_failures = [var.ai_gateway_min_capacity]
}

run "quarantine_override_keeps_explicit_url" {
  command = plan
  variables {
    use_private_gateway_quarantine_proxy = true
    quarantine_proxy_url                 = "https://proxy.example.com/v1/proxy"
  }

  assert {
    condition     = output.quarantine_proxy_url == "https://proxy.example.com/v1/proxy"
    error_message = "An explicit quarantine_proxy_url must win over PrivateLink."
  }
}

