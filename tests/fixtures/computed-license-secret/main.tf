resource "aws_kms_key" "license" {}
resource "aws_kms_key" "sandbox_ca" {}

resource "aws_secretsmanager_secret" "license" {
  name       = "caller-license"
  kms_key_id = aws_kms_key.license.arn
}

resource "aws_secretsmanager_secret_version" "license" {
  secret_id     = aws_secretsmanager_secret.license.arn
  secret_string = "test-license"
}

resource "aws_secretsmanager_secret" "keyrings" {
  for_each = toset(["function", "service-token"])
  name     = "caller-${each.key}-keys"
}

resource "aws_secretsmanager_secret_version" "keyrings" {
  for_each  = aws_secretsmanager_secret.keyrings
  secret_id = each.value.arn
  secret_string = jsonencode({
    active_key_name = "current"
    legacy_key_name = "legacy"
    keys = {
      current = { value = each.key }
      legacy  = { value = "legacy-key" }
    }
  })
}

module "dataplane" {
  source = "../../.."

  deployment_name     = "bt-test"
  braintrust_org_name = "test-org"
  primary_org_name    = "test-org"
  enable_loop_runtime = true
  # Pin Lambda MicroVM sandboxes; this fixture tests license wiring.
  create_sandbox_service      = false
  enable_sandbox_service      = false
  create_loop_runtime_microvm = true

  loop_runtime_extra_env_vars = {
    LOOP_SANDBOX_CA_KMS_KEY = aws_kms_key.sandbox_ca.arn
  }

  function_secret_keys      = { secret_arn = aws_secretsmanager_secret_version.keyrings["function"].secret_id }
  service_token_secret_keys = { secret_arn = aws_secretsmanager_secret_version.keyrings["service-token"].secret_id }
  existing_brainstore_license_key_secret = {
    arn         = aws_secretsmanager_secret_version.license.secret_id
    kms_key_arn = aws_kms_key.license.arn
  }
}
