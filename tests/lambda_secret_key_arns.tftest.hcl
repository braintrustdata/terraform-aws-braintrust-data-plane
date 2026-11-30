mock_provider "aws" {
  source = "./tests/mocks/aws"
}

mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  braintrust_org_name         = "test-org"
  deployment_name             = "bt-test"
  vpc_id                      = "vpc-12345678"
  service_subnet_ids          = ["subnet-1", "subnet-2", "subnet-3"]
  postgres_username           = "postgres"
  postgres_password           = "password"
  postgres_host               = "db.example.internal"
  use_redis_replication_group = false
  redis_host                  = "redis.example.internal"
  redis_port                  = "6379"
  whitelisted_origins         = []
  code_bundle_bucket_arn      = "arn:aws:s3:::bt-test-code-bundles"
  lambda_responses_bucket_arn = "arn:aws:s3:::bt-test-lambda-responses"
  api_security_group_id       = "sg-api"
  api_handler_role_arn        = "arn:aws:iam::123456789012:role/bt-test-APIHandlerRole"
  function_tools_secret_key   = "function-tools-secret"
  enable_ecs_api              = false
  use_quarantine_vpc          = false
  lambda_version_tag_override = "test-version"
}

run "lambdas_receive_secret_arns" {
  command = plan
  module { source = "./modules/services" }

  variables {
    function_secret_arn      = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keys"
    service_token_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-token-keys"
  }

  assert {
    condition = (
      aws_lambda_function.api_handler[0].environment[0].variables["FUNCTION_SECRET_KEY"] == var.function_secret_arn &&
      aws_lambda_function.api_handler[0].environment[0].variables["SERVICE_TOKEN_SECRET_KEY"] == var.service_token_secret_arn &&
      aws_lambda_function.ai_proxy[0].environment[0].variables["FUNCTION_SECRET_KEY"] == var.function_secret_arn &&
      aws_lambda_function.ai_proxy[0].environment[0].variables["SERVICE_TOKEN_SECRET_KEY"] == var.service_token_secret_arn &&
      aws_lambda_function.automation_cron.environment[0].variables["FUNCTION_SECRET_KEY"] == var.function_secret_arn &&
      aws_lambda_function.automation_cron.environment[0].variables["SERVICE_TOKEN_SECRET_KEY"] == var.service_token_secret_arn &&
      aws_lambda_function.billing_cron.environment[0].variables["SERVICE_TOKEN_SECRET_KEY"] == var.service_token_secret_arn &&
      !contains(keys(aws_lambda_function.billing_cron.environment[0].variables), "FUNCTION_SECRET_KEY")
    )
    error_message = "API, proxy, and automation Lambdas must receive both secret ARNs. Billing receives only the service-token ARN."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.api_handler_encryption_secrets[0].policy).Statement[0].Action == "secretsmanager:GetSecretValue" &&
      toset(jsondecode(aws_iam_role_policy.api_handler_encryption_secrets[0].policy).Statement[0].Resource) == toset([var.function_secret_arn, var.service_token_secret_arn]) &&
      toset(jsondecode(aws_iam_role_policy.automation_cron_encryption_secrets[0].policy).Statement[0].Resource) == toset([var.function_secret_arn, var.service_token_secret_arn]) &&
      jsondecode(aws_iam_role_policy.billing_cron_encryption_secrets[0].policy).Statement[0].Resource == [var.service_token_secret_arn]
    )
    error_message = "Each Lambda role may read only the encryption secrets it is given."
  }
}
