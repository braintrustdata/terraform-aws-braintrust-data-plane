mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_kms_public_key" {
    defaults = { public_key = "previous" }
  }
}
mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  deployment_name        = "bt-test"
  braintrust_org_name    = "test-org"
  primary_org_name       = "test-org"
  brainstore_license_key = "test-license"
}

override_module {
  target = module.gateway_usage_signing
  outputs = {
    key_arn    = "arn:aws:kms:us-east-1:123456789012:key/12345678-1234-4abc-8def-123456789012"
    public_key = "managed"
  }
}

run "sign_with_managed_key" {
  command = plan
  assert {
    condition = (
      local.gateway_usage_signing_key.arn == module.gateway_usage_signing[0].key_arn &&
      join(",", local.gateway_usage_public_keys) == "managed"
    )
    error_message = "The deployment key should work without any signer configuration."
  }
}

run "keep_existing_signer_and_trust_both" {
  command = plan
  variables {
    ai_gateway_usage_signing_key  = { arn = "arn:aws:kms:eu-west-1:123456789012:key/12345678-1234-4abc-8def-123456789011" }
    braintrust_api_extra_env_vars = { GATEWAY_USAGE_SIGNING_PUBLIC_KEY = "previous,hosted" }
  }
  assert {
    condition = (
      local.gateway_usage_signing_key.arn == var.ai_gateway_usage_signing_key.arn &&
      data.aws_kms_public_key.existing_gateway_usage[0].region == "eu-west-1" &&
      join(",", local.gateway_usage_public_keys) == "previous,managed"
    )
    error_message = "Preserve the existing signer and trust each public key once."
  }
}

run "discover_existing_public_key" {
  command = plan
  variables {
    ai_gateway_usage_signing_key = { arn = "arn:aws:kms:us-east-1:123456789012:key/12345678-1234-4abc-8def-123456789011" }
  }
  assert {
    condition     = join(",", local.gateway_usage_public_keys) == "previous,managed"
    error_message = "An explicit signer should not need a separate API override."
  }
}

run "keep_an_environment_signer" {
  command = plan
  variables {
    ai_gateway_extra_env_vars     = { GATEWAY_USAGE_SIGNING_KEY_ARN = "arn:aws:kms:us-east-1:123456789012:key/12345678-1234-4abc-8def-123456789011" }
    braintrust_api_extra_env_vars = { GATEWAY_USAGE_SIGNING_PUBLIC_KEY = "previous" }
  }
  assert {
    condition = (
      local.gateway_usage_signing_key == null &&
      one(local.gateway_usage_public_keys) == "managed"
    )
    error_message = "The new local signer must not supersede an existing environment signer."
  }
}

run "restrict_managed_signing_to_gateway" {
  command = plan
  module { source = "./modules/gateway-usage-signing" }
  variables {
    gateway_role_arn = "arn:aws:iam::123456789012:role/gateway"
  }
  assert {
    condition = (
      aws_kms_key.gateway_usage.key_usage == "SIGN_VERIFY" &&
      aws_kms_key.gateway_usage.customer_master_key_spec == "RSA_2048" &&
      jsondecode(aws_kms_key.gateway_usage.policy).Statement[1].Principal.AWS == var.gateway_role_arn &&
      jsondecode(aws_kms_key.gateway_usage.policy).Statement[1].Action == "kms:Sign" &&
      jsondecode(aws_kms_key.gateway_usage.policy).Statement[1].Condition.StringEquals["kms:SigningAlgorithm"] == "RSASSA_PKCS1_V1_5_SHA_256"
    )
    error_message = "Grant the task role only RS256 signing on the new key."
  }
}

run "preserve_secret_backed_signer" {
  command = plan
  variables {
    ai_gateway_extra_secrets = [{
      name      = "GATEWAY_USAGE_SIGNING_KEY_ARN"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:old-signer"
    }]
  }
  assert {
    condition     = local.gateway_usage_signing_key == null && one(local.gateway_usage_public_keys) == "managed"
    error_message = "The injected signer must remain active while the API learns the new key."
  }
}
