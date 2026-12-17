locals {
  automation_cron_base_function_name = "AutomationCron"
  automation_cron_function_name      = "${var.deployment_name}-${local.automation_cron_base_function_name}"
  automation_cron_function_arn       = "${local.lambda_function_arn_base}${local.automation_cron_function_name}"
  automation_cron_original_handler   = "index.handler"
}

resource "aws_lambda_function" "automation_cron" {
  depends_on = [
    aws_lambda_invocation.invoke_database_migration,
    terraform_data.brainstore_deployment,
  ]

  function_name = local.automation_cron_function_name
  s3_bucket     = local.lambda_s3_bucket
  s3_key        = local.lambda_versions[local.automation_cron_base_function_name]
  role          = var.automation_cron_role_arn
  handler       = local.observability_enabled ? local.nodejs_datadog_handler : local.automation_cron_original_handler
  runtime       = "nodejs22.x"
  timeout       = 300
  memory_size   = 2048
  architectures = ["arm64"]
  kms_key_arn   = var.kms_key_arn

  layers = concat(
    [local.duckdb_nodejs_arm64_layer_arn],
    local.observability_enabled ? [local.datadog_node_layer_arn, local.datadog_extension_arm_layer_arn] : []
  )

  ephemeral_storage {
    size = 4096
  }

  environment {
    variables = merge({
      ORG_NAME                                  = var.braintrust_org_name
      BRAINTRUST_LEGACY_IDS                     = "true" # emit v3 spans in py+ts sdks. remove this setting when v4 migration is complete
      PG_URL                                    = local.postgres_url
      REDIS_HOST                                = var.redis_host
      REDIS_PORT                                = var.redis_port
      REDIS_URL                                 = local.redis_url
      BRAINSTORE_ENABLED                        = var.brainstore_enabled
      BRAINSTORE_BACKFILL_HISTORICAL_BATCH_SIZE = var.brainstore_etl_batch_size
      BRAINSTORE_BACKFILL_ENABLE_NONHISTORICAL  = var.brainstore_default
      BRAINSTORE_URL                            = local.brainstore_url
      BRAINSTORE_WRITER_URL                     = local.brainstore_writer_url
      BRAINSTORE_REALTIME_WAL_BUCKET            = local.brainstore_s3_bucket
      CODE_BUNDLE_BUCKET                        = local.code_bundle_bucket_id
      FUNCTION_SECRET_KEY                       = var.function_tools_secret_key
      SERVICE_TOKEN_SECRET_KEY                  = var.service_token_secret_key == null ? var.function_tools_secret_key : var.service_token_secret_key
      CRON_OVERRIDE_SECRET_KEY                  = random_password.service_token_secret_key.result
      },
      local.redis_extra_env_vars,
      var.extra_env_vars.AutomationCron,
      local.observability_enabled ? merge(local.datadog_env_vars, {
        DD_SERVICE        = local.automation_cron_base_function_name
        DD_LAMBDA_HANDLER = local.automation_cron_original_handler
      }) : {}
    )
  }

  logging_config {
    log_format = local.observability_enabled ? "JSON" : "Text"
    log_group  = "/braintrust/${var.deployment_name}/${local.automation_cron_function_name}"
  }

  vpc_config {
    subnet_ids         = var.service_subnet_ids
    security_group_ids = [var.api_security_group_id]
  }

  tracing_config {
    mode = "PassThrough"
  }

  tags = local.common_tags
}

resource "aws_scheduler_schedule" "automation_cron" {
  name        = "${var.deployment_name}-automation-cron-schedule"
  group_name  = aws_scheduler_schedule_group.scheduled_jobs.name
  description = "Trigger automation cron Lambda function."

  schedule_expression          = "rate(10 minutes)"
  schedule_expression_timezone = "UTC"
  state                        = var.enable_scheduled_jobs && !var.pause_deployment ? null : "DISABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = local.automation_cron_function_arn
    role_arn = var.automation_cron_schedule_role_arn
    input    = local.scheduled_event_input

    retry_policy {
      maximum_event_age_in_seconds = 86400
      maximum_retry_attempts       = 185
    }
  }
}

# The v7 rule stays for v8.0 and is disabled once its schedule exists, so a
# failed Scheduler create leaves this job running on the rule. The depends_on
# orders the disable after the schedule, which no value reference expresses.
# The release after v8.0 deletes the rule, its target and its permission.
resource "aws_cloudwatch_event_rule" "automation_cron_schedule" {
  name                = "${var.deployment_name}-automation-cron-schedule"
  description         = "Trigger automation cron Lambda function."
  schedule_expression = "rate(10 minutes)"
  state               = "DISABLED"
  tags                = local.common_tags

  depends_on = [aws_scheduler_schedule.automation_cron]
}

resource "aws_cloudwatch_event_target" "automation_cron_target" {
  rule      = aws_cloudwatch_event_rule.automation_cron_schedule.name
  target_id = "AutomationCronLambdaTarget"
  arn       = aws_lambda_function.automation_cron.arn
}

# External IAM mode (create_iam = false) writes no Lambda permission or S3 bucket
# policy, because security owns them there. The rule above is disabled, so a stack
# without this permission has no job that needs it.
resource "aws_lambda_permission" "allow_automation_cron_eventbridge" {
  count = var.manage_lambda_permissions ? 1 : 0

  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.automation_cron.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.automation_cron_schedule.arn
}
