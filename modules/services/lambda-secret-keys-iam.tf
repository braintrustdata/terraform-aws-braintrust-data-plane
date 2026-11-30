resource "aws_iam_role_policy" "api_handler_encryption_secrets" {
  count = !var.enable_ecs_api && length(local.api_encryption_secret_arns) > 0 ? 1 : 0

  name = "${var.deployment_name}-APIHandlerEncryptionSecrets"
  role = local.api_handler_role_name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:GetSecretValue"
      Resource = local.api_encryption_secret_arns
    }]
  })
}

resource "aws_iam_role_policy" "automation_cron_encryption_secrets" {
  count = length(local.cron_encryption_secret_arns) > 0 ? 1 : 0

  name = "${var.deployment_name}-AutomationCronEncryptionSecrets"
  role = aws_iam_role.automation_cron_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:GetSecretValue"
      Resource = local.cron_encryption_secret_arns
    }]
  })
}

resource "aws_iam_role_policy" "billing_cron_encryption_secrets" {
  count = length(local.billing_encryption_secret_arns) > 0 ? 1 : 0

  name = "${var.deployment_name}-BillingCronEncryptionSecrets"
  role = aws_iam_role.billing_cron.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:GetSecretValue"
      Resource = local.billing_encryption_secret_arns
    }]
  })
}
