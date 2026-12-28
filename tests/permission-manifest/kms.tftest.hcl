# Generation profile for modules/kms. See iam.tftest.hcl.

# The module's postcondition compares the Auto Scaling service-linked role to a
# literal arn:aws: ARN, so this file keeps the repository mock's role data
# source, which returns that ARN.
mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_partition" {
    defaults = { partition = "aws-manifest", dns_suffix = "amazonaws.com" }
  }
}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

run "kms_key_policy" {
  command = apply
  module { source = "./modules/kms" }

  variables {
    deployment_name = "bt-manifest"
  }
}

run "loop_runtime_sandbox_ca_key_policy" {
  command = apply
  module { source = "./modules/loop-runtime-sandbox-ca-key" }

  variables {
    create_key      = true
    deployment_name = "bt-manifest"
  }

  assert {
    condition     = aws_kms_key.sandbox_ca[0].enable_key_rotation
    error_message = "The sandbox CA wrapping key must rotate automatically."
  }
}

run "gateway_usage_signing_key_policy" {
  command = apply
  module { source = "./modules/gateway-usage-signing" }

  variables {
    deployment_name  = "bt-manifest"
    gateway_role_arn = "arn:aws-manifest:iam::123456789012:role/manifest-iam.gateway_task"
  }

  override_resource {
    target = aws_kms_key.gateway_usage
    values = { arn = "arn:aws:kms:us-east-1:123456789012:key/12345678-1234-4abc-8def-123456789011" }
  }
}
