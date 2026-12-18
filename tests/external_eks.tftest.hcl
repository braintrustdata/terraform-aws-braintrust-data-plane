# Plan-mode smoke tests for use_deployment_mode_external_eks.
#
# Primary signal: plan succeeds with services/api_ecs/ingress/brainstore skipped.

mock_provider "aws" {
  source = "./tests/mocks/aws"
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
    condition     = length(data.aws_kms_public_key.gateway_usage) == 0
    error_message = "External EKS must leave Gateway signing key management to the caller."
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

  assert {
    condition = (
      length(data.aws_kms_public_key.gateway_usage) == 1
      && contains(keys(local.gateway_usage_api_env_vars), "GATEWAY_USAGE_SIGNING_PUBLIC_KEY")
    )
    error_message = "The standard Gateway must use a dedicated, tagged KMS signing key and give the API its public key."
  }
}

run "retains_an_existing_api_verifier_secret_in_ecs" {
  command = plan

  variables {
    use_deployment_mode_external_eks = false
    braintrust_api_extra_secrets = [{
      name      = "GATEWAY_USAGE_SIGNING_PUBLIC_KEY"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:hosted-gateway-public-key"
    }]
  }

  override_resource {
    target          = module.iam.aws_kms_key.gateway_usage[0]
    override_during = plan
    values          = { arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001" }
  }

  override_data {
    target          = data.aws_kms_public_key.gateway_usage[0]
    override_during = plan
    values = {
      arn        = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001"
      public_key = "managed-public-key"
    }
  }

  assert {
    condition = (
      length(data.aws_kms_public_key.gateway_usage) == 1 &&
      length(local.gateway_usage_api_env_vars) == 0 &&
      local.gateway_usage_uses_managed_signer &&
      local.gateway_usage_signing_key.arn == "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000001"
    )
    error_message = "The default signer must activate while the existing verifier is loaded through Secrets Manager."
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
