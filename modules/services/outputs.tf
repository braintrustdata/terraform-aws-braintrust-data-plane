output "monitoring_functions" {
  description = "Core Lambda functions keyed by stable logical role for monitoring integrations."
  value = merge(
    {
      billing-cron = {
        function_name   = aws_lambda_function.billing_cron.function_name
        timeout_seconds = aws_lambda_function.billing_cron.timeout
      }
      automation-cron = {
        function_name   = aws_lambda_function.automation_cron.function_name
        timeout_seconds = aws_lambda_function.automation_cron.timeout
      }
      catchup-etl = {
        function_name   = aws_lambda_function.catchup_etl.function_name
        timeout_seconds = aws_lambda_function.catchup_etl.timeout
      }
    },
    var.enable_quarantine_pruner ? {
      quarantine-pruner = {
        function_name   = aws_lambda_function.quarantine_pruner[0].function_name
        timeout_seconds = aws_lambda_function.quarantine_pruner[0].timeout
      }
    } : {},
  )
}

output "migrate_database_arn" {
  description = "The ARN of the migrate database lambda function"
  value       = aws_lambda_function.migrate_database.arn
}

output "database_migration_id" {
  description = "Completion token for the database migration invocation. The API ECS services depend on this so new API ECS tasks do not start before migrate finishes. A fixed token when invoke_database_migrations is false, because apply did not call the function."
  value       = var.invoke_database_migrations ? aws_lambda_invocation.invoke_database_migration[0].id : "not-invoked"
}

output "catchup_etl_arn" {
  description = "The ARN of the catchup etl lambda function"
  value       = aws_lambda_function.catchup_etl.arn
}

output "quarantine_function_role_arn" {
  description = "Quarantine execution role after the warmup invocation completes. Null when quarantine is disabled."
  value       = var.use_quarantine_vpc ? var.quarantine_function_role_arn : null

  depends_on = [aws_lambda_invocation.invoke_quarantine_warmup]
}

output "quarantine_warmup_arn" {
  description = "The ARN of the quarantine warmup lambda function. Only created when use_deployment_mode_external_eks is false."
  value       = one(aws_lambda_function.quarantine_warmup[*].arn)
}

output "lambda_security_group_id" {
  description = "The ID of the security group for the Lambda functions"
  value       = aws_security_group.lambda.id
}

output "automation_cron_redis_url" {
  description = "REDIS_URL rendered on the automation cron function."
  value       = aws_lambda_function.automation_cron.environment[0].variables["REDIS_URL"]
  sensitive   = true
}

output "quarantine_lambda_security_group_id" {
  description = "The ID of the security group for the quarantine Lambda functions"
  value       = var.quarantine_lambda_security_group_id
}

