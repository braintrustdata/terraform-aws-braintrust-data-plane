mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_partition" { defaults = { partition = "aws", dns_suffix = "amazonaws.com" } }
  mock_data "aws_secretsmanager_secret_version" {
    defaults = {
      version_id    = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
      secret_string = "existing-key"
    }
  }
}
mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}
variables {
  create_sandbox_service      = false
  enable_sandbox_service      = false
  create_loop_runtime_microvm = true
  deployment_name             = "bt-test"
  braintrust_org_name         = "test-org"
  primary_org_name            = "test-org"
  brainstore_license_key      = "test-license"
}

run "managed_key" {
  command = plan
  variables { internal_observability_api_key = "test-key" }
  assert {
    condition     = length(aws_secretsmanager_secret.internal_observability_api_key) == 1 && length(data.aws_secretsmanager_secret_version.internal_observability_api_key) == 0 && local.use_internal_observability_secret
    error_message = "A supplied key value must create the managed secret and enable observability."
  }
}

run "existing_secret" {
  command = plan
  variables {
    existing_internal_observability_api_key_secret = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-observability" }
  }
  assert {
    condition = (
      length(aws_secretsmanager_secret.internal_observability_api_key) == 0 &&
      length(aws_secretsmanager_secret_version.internal_observability_api_key) == 0 &&
      local.use_internal_observability_secret &&
      local.internal_observability_api_key_secret_arn == var.existing_internal_observability_api_key_secret.arn &&
      local.internal_observability_api_key_secret_version == "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    )
    error_message = "An existing secret must enable observability and supply its ARN and current version without a managed copy."
  }
}

run "existing_secret_takes_precedence" {
  command = plan
  variables {
    internal_observability_api_key                 = "ignored-key"
    existing_internal_observability_api_key_secret = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-observability" }
  }
  assert {
    condition     = !local.create_internal_observability_secret && local.internal_observability_api_key_secret_arn == var.existing_internal_observability_api_key_secret.arn
    error_message = "An existing secret must take precedence over a supplied key value."
  }
}

run "invalid_secret_arn_rejected" {
  command = plan
  variables {
    existing_internal_observability_api_key_secret = { arn = "not-a-secret-arn" }
  }
  expect_failures = [var.existing_internal_observability_api_key_secret]
}

run "standalone_iam_grants_existing_secret_exactly" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region                                             = "us-east-1"
    account_id                                         = "123456789012"
    iam_owner                                          = "customer"
    internal_observability_enabled                     = true
    existing_internal_observability_api_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-observability-AbCdEf"
  }

  assert {
    condition = alltrue([
      for policy in [
        aws_iam_role_policy.api_ecs_task_execution_secrets[0].policy,
        aws_iam_role_policy.gateway_task_execution_secrets[0].policy,
        aws_iam_role_policy.brainstore_secrets_access[0].policy,
      ] :
      contains(flatten([for s in jsondecode(policy).Statement : try(tolist(s.Resource), [s.Resource])]), var.existing_internal_observability_api_key_secret_arn) &&
      !strcontains(policy, "internal-observability/api-key")
    ])
    error_message = "With an existing secret, every role that reads the key must get its exact ARN and no module secret pattern."
  }
}

run "external_eks_skips_existing_secret" {
  command = plan
  variables {
    use_deployment_mode_external_eks               = true
    enable_eks_pod_identity                        = true
    existing_internal_observability_api_key_secret = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-observability" }
  }
  assert {
    condition     = length(data.aws_secretsmanager_secret_version.internal_observability_api_key) == 0 && !local.use_internal_observability_secret && local.internal_observability_api_key_secret_arn == ""
    error_message = "External EKS has no consumers, so it must neither read the existing secret nor pass it on."
  }
}

run "standalone_iam_empty_existing_arn_matches_unset" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region                                             = "us-east-1"
    account_id                                         = "123456789012"
    iam_owner                                          = "customer"
    internal_observability_enabled                     = true
    existing_internal_observability_api_key_secret_arn = ""
  }

  assert {
    condition     = strcontains(aws_iam_role_policy.api_ecs_task_execution_secrets[0].policy, "internal-observability/api-key") && !contains(keys(output.policy_inputs), "existing_internal_observability_api_key_secret_arn")
    error_message = "An empty existing ARN must grant and hash the same as an unset one."
  }
}

run "standalone_iam_existing_arn_without_observability_hashes_like_unset" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region                                             = "us-east-1"
    account_id                                         = "123456789012"
    iam_owner                                          = "customer"
    internal_observability_enabled                     = false
    existing_internal_observability_api_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-observability-AbCdEf"
  }

  assert {
    condition     = !contains(keys(output.policy_inputs), "existing_internal_observability_api_key_secret_arn")
    error_message = "With observability off, the existing ARN shapes no policy, so it must not change the hash."
  }
}
