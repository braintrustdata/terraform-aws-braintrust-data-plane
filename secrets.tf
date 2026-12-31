data "aws_secretsmanager_secret_version" "function_secret_keys" {
  count = !var.use_deployment_mode_external_eks && var.function_secret_keys != null ? 1 : 0

  secret_id = var.function_secret_keys.secret_arn
}

data "aws_secretsmanager_secret_version" "service_token_secret_keys" {
  count = !var.use_deployment_mode_external_eks && var.service_token_secret_keys != null ? 1 : 0

  secret_id = var.service_token_secret_keys.secret_arn
}

locals {
  function_keyring_secret_arn      = try(var.function_secret_keys.secret_arn, null)
  service_token_keyring_secret_arn = try(var.service_token_secret_keys.secret_arn, null)
  function_secret_key              = !var.use_deployment_mode_external_eks && var.function_secret_keys != null ? data.aws_secretsmanager_secret_version.function_secret_keys[0].secret_string : module.services_common.function_tools_secret_key
  service_token_secret_key         = !var.use_deployment_mode_external_eks && var.service_token_secret_keys != null ? data.aws_secretsmanager_secret_version.service_token_secret_keys[0].secret_string : module.services_common.function_tools_secret_key
  # The secrets that hold those keys, for consumers that inject them by ARN.
  function_secret_arn      = local.function_keyring_secret_arn == null ? module.services_common.function_tools_secret_arn : local.function_keyring_secret_arn
  service_token_secret_arn = local.service_token_keyring_secret_arn == null ? module.services_common.function_tools_secret_arn : local.service_token_keyring_secret_arn
}

resource "aws_secretsmanager_secret" "database_url_override" {
  count = local.use_assembled_database_url ? 1 : 0

  name_prefix = "${var.deployment_name}/DatabaseUrlOverride-${local.database_url_override_suffix}-"
  description = "PostgreSQL URL for the configured database connection"
  kms_key_id  = local.kms_key_arn

  lifecycle {
    create_before_destroy = true
  }

  tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, local.all_custom_tags)
}

resource "aws_secretsmanager_secret_version" "database_url_override" {
  count = length(aws_secretsmanager_secret.database_url_override)

  secret_id = aws_secretsmanager_secret.database_url_override[0].id
  # urlencode uses query-string encoding for spaces; PostgreSQL URIs require %20.
  secret_string = "postgres://${replace(urlencode(local.postgres_username), "+", "%20")}:${replace(urlencode(local.postgres_password), "+", "%20")}@${local.postgres_host}:${local.postgres_port}/postgres?sslmode=require"
}

resource "aws_secretsmanager_secret" "internal_observability_api_key" {
  count = local.create_internal_observability_secret ? 1 : 0

  name                    = "${var.deployment_name}/internal-observability/api-key"
  recovery_window_in_days = 0
  kms_key_id              = local.kms_key_arn

  tags = merge({
    Name                     = "${var.deployment_name}-internal-observability-api-key"
    BraintrustDeploymentName = var.deployment_name
  }, local.all_custom_tags)
}

resource "aws_secretsmanager_secret_version" "internal_observability_api_key" {
  count = local.create_internal_observability_secret ? 1 : 0

  secret_id     = aws_secretsmanager_secret.internal_observability_api_key[0].id
  secret_string = var.internal_observability_api_key
}

# The service Lambdas take the key as a plain environment variable, so this
# reads the value as well as the AWSCURRENT version. External EKS creates
# neither the Lambdas nor any other consumer, so it skips the read.
data "aws_secretsmanager_secret_version" "internal_observability_api_key" {
  count = local.use_existing_internal_observability_secret && !var.use_deployment_mode_external_eks ? 1 : 0

  secret_id = var.existing_internal_observability_api_key_secret.arn
}

resource "aws_secretsmanager_secret" "brainstore_license_key" {
  count = local.create_brainstore_license_secret ? 1 : 0

  name                    = "${var.deployment_name}/brainstore/license-key"
  recovery_window_in_days = 0
  kms_key_id              = local.kms_key_arn

  tags = merge({
    Name                     = "${var.deployment_name}-brainstore-license-key"
    BraintrustDeploymentName = var.deployment_name
  }, local.all_custom_tags)
}

resource "aws_secretsmanager_secret_version" "brainstore_license_key" {
  count = local.create_brainstore_license_secret ? 1 : 0

  secret_id     = aws_secretsmanager_secret.brainstore_license_key[0].id
  secret_string = var.brainstore_license_key
}

# Read version metadata only. The existing license value stays outside Terraform state.
data "aws_secretsmanager_secret_versions" "brainstore_license_key" {
  count = !var.use_deployment_mode_external_eks && local.use_existing_brainstore_license_secret ? 1 : 0

  secret_id = var.existing_brainstore_license_key_secret.arn

  lifecycle {
    postcondition {
      condition     = length([for version in self.versions : version.version_id if contains(version.version_stages, "AWSCURRENT")]) == 1
      error_message = "The existing license secret must have exactly one AWSCURRENT version."
    }
  }
}
