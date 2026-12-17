locals {
  migrate_database_base_function_name = "MigrateDatabaseFunction"
  migrate_database_function_name      = "${var.deployment_name}-${local.migrate_database_base_function_name}"
  migrate_database_original_handler   = "lambda_function.lambda_handler"
}

resource "aws_lambda_function" "migrate_database" {
  function_name = local.migrate_database_function_name
  s3_bucket     = local.lambda_s3_bucket
  s3_key        = local.lambda_versions[local.migrate_database_base_function_name]
  role          = var.migrate_database_role_arn
  handler       = local.observability_enabled ? local.python_datadog_handler : local.migrate_database_original_handler
  runtime       = "python3.13"
  memory_size   = 1024
  timeout       = 900
  publish       = true
  kms_key_arn   = var.kms_key_arn

  layers = local.observability_enabled ? [local.datadog_python_layer_arn, local.datadog_extension_layer_arn] : []

  logging_config {
    log_format = local.observability_enabled ? "JSON" : "Text"
    log_group  = "/braintrust/${var.deployment_name}/${local.migrate_database_function_name}"
  }
  environment {
    variables = merge({
      BRAINTRUST_LEGACY_IDS           = "true" # emit v3 spans in py+ts sdks. remove this setting when v4 migration is complete
      BRAINTRUST_RUN_DRAFT_MIGRATIONS = var.run_draft_migrations
      PG_URL                          = local.postgres_url
      INSERT_LOGS2                    = "true"
      },
      var.extra_env_vars.MigrateDatabaseFunction,
      local.observability_enabled ? merge(local.datadog_env_vars, {
        DD_SERVICE        = local.migrate_database_base_function_name
        DD_LAMBDA_HANDLER = local.migrate_database_original_handler
      }) : {}
    )
  }

  vpc_config {
    subnet_ids         = var.service_subnet_ids
    security_group_ids = [var.api_security_group_id]
  }

  tags = local.common_tags
}

# This is mainly for convenience to be able to manually invoke the latest
resource "aws_lambda_alias" "migrate_database_live" {
  name             = "live"
  function_name    = aws_lambda_function.migrate_database.function_name
  function_version = aws_lambda_function.migrate_database.version
}

# Invoke when this resource is created and whenever the function version changes.
# The moved block only preserves an invocation already in state, so an upgrade
# does not call the function again. Turning the flag from false to true creates
# the resource and does call the function. Turning it off destroys the
# invocation and does not call the function.
resource "aws_lambda_invocation" "invoke_database_migration" {
  count = var.invoke_database_migrations && !var.pause_deployment ? 1 : 0

  function_name = aws_lambda_function.migrate_database.function_name
  input         = jsonencode({})
  triggers = {
    function_version = aws_lambda_function.migrate_database.version
  }
}

moved {
  from = aws_lambda_invocation.invoke_database_migration
  to   = aws_lambda_invocation.invoke_database_migration[0]
}
