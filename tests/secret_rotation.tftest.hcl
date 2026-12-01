mock_provider "aws" {
  source = "./tests/mocks/aws"
}
mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

override_data {
  target = data.aws_secretsmanager_secret_version.function_secret_keys
  values = {
    secret_string = "{\"active_key_name\":\"current\",\"legacy_key_name\":\"old\",\"keys\":{\"old\":{\"value\":\"legacy-key\"},\"current\":{\"value\":\"function-key\"}}}"
  }
}

override_data {
  target = data.aws_secretsmanager_secret_version.service_token_secret_keys
  values = {
    secret_string = "{\"active_key_name\":\"current\",\"legacy_key_name\":\"old\",\"keys\":{\"old\":{\"value\":\"legacy-key\"},\"current\":{\"value\":\"service-token-key\"}}}"
  }
}

override_module {
  target = module.services_common
  outputs = {
    function_tools_secret_key             = "legacy-key"
    function_tools_secret_arn             = "arn:aws:secretsmanager:us-east-1:123456789012:secret:legacy"
    api_handler_role_arn                  = "arn:aws:iam::123456789012:role/bt-test-api"
    api_handler_role_name                 = "bt-test-api"
    api_security_group_id                 = "sg-11111111111111111"
    brainstore_instance_security_group_id = "sg-22222222222222222"
    brainstore_iam_role_name              = "bt-test-brainstore"
    brainstore_iam_role_arn               = "arn:aws:iam::123456789012:role/bt-test-brainstore"
    quarantine_invoke_role_arn            = "arn:aws:iam::123456789012:role/bt-test-quarantine-invoke"
    quarantine_function_role_arn          = "arn:aws:iam::123456789012:role/bt-test-quarantine"
    quarantine_lambda_security_group_id   = "sg-33333333333333333"
  }
}

variables {
  deployment_name        = "bt-test"
  braintrust_org_name    = "test-org"
  primary_org_name       = "test-org"
  brainstore_license_key = "test-license"
  postgres_connection_override = {
    credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:postgres-credentials"
  }
}

# Verify omitted ARNs preserve legacy keys without fetching either keyring.
run "legacy_defaults" {
  command = plan
  assert {
    condition     = local.function_secret_key == "legacy-key" && local.service_token_secret_key == "legacy-key"
    error_message = "Unset keyring inputs must preserve both legacy keys."
  }
  assert {
    condition     = length(data.aws_secretsmanager_secret_version.function_secret_keys) == 0 && length(data.aws_secretsmanager_secret_version.service_token_secret_keys) == 0
    error_message = "Unset keyring inputs must not read Secrets Manager."
  }
}

# Verify a function keyring leaves service tokens on the legacy key without an unused read.
run "function_keyring_preserves_legacy_service_tokens" {
  command = plan
  variables {
    function_secret_keys = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring" }
  }
  assert {
    condition = (
      jsondecode(local.function_secret_key).keys.current.value == "function-key" && local.service_token_secret_key == "legacy-key" &&
      data.aws_secretsmanager_secret_version.function_secret_keys[0].secret_id == var.function_secret_keys.secret_arn &&
      length(data.aws_secretsmanager_secret_version.service_token_secret_keys) == 0
    )
    error_message = "A function keyring must not change the service-token key."
  }
}

# Verify a service-token keyring leaves function secrets on the legacy key without an unused read.
run "service_token_keyring_preserves_legacy_function_secrets" {
  command = plan
  variables {
    service_token_secret_keys = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-keyring" }
  }
  assert {
    condition = (
      jsondecode(local.service_token_secret_key).keys.current.value == "service-token-key" && local.function_secret_key == "legacy-key" &&
      data.aws_secretsmanager_secret_version.service_token_secret_keys[0].secret_id == var.service_token_secret_keys.secret_arn &&
      length(data.aws_secretsmanager_secret_version.function_secret_keys) == 0
    )
    error_message = "A service-token keyring must not change the function key."
  }
}

# Verify configuring both keyrings keeps their distinct encryption material separate.
run "independent_keyrings" {
  command = plan
  variables {
    function_secret_keys      = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring" }
    service_token_secret_keys = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-keyring" }
  }
  assert {
    condition     = jsondecode(local.function_secret_key).keys.current.value == "function-key" && jsondecode(local.service_token_secret_key).keys.current.value == "service-token-key"
    error_message = "Function and service-token keyrings must retain their own key material."
  }
}
