output "ai_proxy_url" {
  description = "The URL of the AI proxy lambda function. Null when enable_ecs_api is true."
  value       = one(aws_lambda_function_url.ai_proxy[*].function_url)
}

output "api_handler_arn" {
  description = "The ARN of the API handler lambda function. Null when enable_ecs_api is true."
  value       = one(aws_lambda_function.api_handler[*].arn)
}

output "monitoring_functions" {
  description = "Core Lambda functions keyed by stable logical role for monitoring integrations."
  value = merge(
    var.enable_ecs_api ? {} : {
      api-handler = {
        function_name   = aws_lambda_function.api_handler[0].function_name
        timeout_seconds = aws_lambda_function.api_handler[0].timeout
      }
      ai-proxy = {
        function_name   = aws_lambda_function.ai_proxy[0].function_name
        timeout_seconds = aws_lambda_function.ai_proxy[0].timeout
      }
    },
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

output "ai_proxy_arn" {
  description = "The ARN of the AI proxy lambda function. Null when enable_ecs_api is true."
  value       = one(aws_lambda_function.ai_proxy[*].arn)
}

output "migrate_database_arn" {
  description = "The ARN of the migrate database lambda function"
  value       = aws_lambda_function.migrate_database.arn
}

output "database_migration_id" {
  description = "Completion token for the database migration invocation. The API ECS services depend on this so new API ECS tasks do not start before migrate finishes."
  value       = aws_lambda_invocation.invoke_database_migration.id
}

output "catchup_etl_arn" {
  description = "The ARN of the catchup etl lambda function"
  value       = aws_lambda_function.catchup_etl.arn
}

output "quarantine_warmup_arn" {
  description = "The ARN of the quarantine warmup lambda function. Only created when use_deployment_mode_external_eks is false."
  value       = one(aws_lambda_function.quarantine_warmup[*].arn)
}

output "lambda_security_group_id" {
  description = "The ID of the security group for the Lambda functions"
  value       = aws_security_group.lambda.id
}

output "quarantine_lambda_security_group_id" {
  description = "The ID of the security group for the quarantine Lambda functions"
  value       = var.quarantine_lambda_security_group_id
}

output "ai_proxy_url_ssm_arn" {
  description = "The ARN of the SSM parameter containing the AI proxy URL. Null when enable_ecs_api is true."
  value       = one(aws_ssm_parameter.ai_proxy_url[*].arn)
}

output "ai_proxy_url_ssm_parameter_name" {
  description = "The name of the SSM parameter containing the AI proxy URL. Null when enable_ecs_api is true."
  value       = one(aws_ssm_parameter.ai_proxy_url[*].name)
}

output "quarantine_function_role_arn" {
  description = "Execution role ARN after native quarantine lifecycle initialization."
  value       = local.quarantine_runtime_role_arn
}
