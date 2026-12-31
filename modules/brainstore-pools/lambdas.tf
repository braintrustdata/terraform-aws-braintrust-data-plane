data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

locals {
  partition          = data.aws_partition.current.partition
  region             = data.aws_region.current.region
  account_id         = data.aws_caller_identity.current.account_id
  asset_bucket       = "braintrust-assets-${local.region}"
  sync_function_name = "${var.deployment_name}-BrainstorePoolDeployment"
  cron_function_name = "${var.deployment_name}-BrainstorePoolCron"

  # api-ts names pool services brainstore-reader-<pool> and pool target groups bstr-*.
  shared_reader_service_arn     = "arn:${local.partition}:ecs:${local.region}:${local.account_id}:service/${local.cluster_name}/brainstore-reader"
  pool_service_arn_pattern      = "${local.shared_reader_service_arn}-*"
  pool_task_definition_pattern  = "arn:${local.partition}:ecs:${local.region}:${local.account_id}:task-definition/${local.cluster_name}-brainstore-reader-*:*"
  pool_target_group_arn_pattern = "arn:${local.partition}:elasticloadbalancing:${local.region}:${local.account_id}:targetgroup/bstr-*/*"

  # urlencode uses query-string encoding for spaces; PostgreSQL URIs require %20.
  postgres_url = "postgres://${replace(urlencode(var.postgres_username), "+", "%20")}:${replace(urlencode(var.postgres_password), "+", "%20")}@${var.postgres_host}:${var.postgres_port}/postgres"

  base_task_definitions = {
    for size, task_definition in aws_ecs_task_definition.brainstore_reader :
    size => "${task_definition.family}:${task_definition.revision}"
  }

  # The EU design has one pools cluster and no ECS shared reader, so all three
  # cluster variables name the same cluster.
  cluster_env_vars = {
    BRAINSTORE_ECS_CLUSTER_NAME          = local.cluster_name
    BRAINSTORE_MANAGED_POOL_ECS_CLUSTERS = local.cluster_name
    BRAINSTORE_NEW_POOL_ECS_CLUSTER      = local.cluster_name
  }
  pool_env_vars = merge(local.cluster_env_vars, {
    BRAINSTORE_ECS_BASE_TASK_DEFINITIONS = join(",", [for size, task_definition in local.base_task_definitions : "${size}=${task_definition}"])
  })

  # Listener rule ARNs are listener-rule/app/<alb>/<alb-id>/<listener-id>/<rule-id>.
  pool_listener_rule_arns = [
    for listener in aws_lb_listener.pools :
    "${replace(listener.arn, ":listener/", ":listener-rule/")}/*"
  ]

  # A pool sync reruns when its input changes, so the input carries the base
  # revisions, like TaskDefinitionArns on the CloudFormation custom resource.
  # The handler ignores keys it doesn't read. returnOnTimeout reports pools
  # still rolling out as pending, and makes a later sync wait for them instead
  # of skipping them as in sync.
  sync_input = {
    prewarmCapacity     = true
    returnOnTimeout     = true
    baseTaskDefinitions = local.base_task_definitions
  }
}

data "http" "pool_deployment_artifact" {
  url                = "https://${local.asset_bucket}.s3.${local.region}.amazonaws.com/lambda/BrainstorePoolDeployment/version-${var.version_tag}"
  request_timeout_ms = 10000
  retry {
    attempts     = 5
    min_delay_ms = 500
    max_delay_ms = 5000
  }
  lifecycle {
    postcondition {
      condition     = self.status_code == 200 && can(regex("^lambda/BrainstorePoolDeployment/versions/[a-f0-9]+\\.zip$", trimspace(self.response_body)))
      error_message = "The BrainstorePoolDeployment artifact for API version ${var.version_tag} must be published in this region before enabling dedicated compute."
    }
  }
}

data "aws_iam_policy_document" "lambda_assume_role" {
  statement {
    sid     = "AllowLambdaAssumeRole"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

# Pool sync: rolls every pool onto the latest base revisions on apply.

resource "aws_iam_role" "pool_sync" {
  name                 = "${var.deployment_name}-brainstore-pool-sync"
  assume_role_policy   = data.aws_iam_policy_document.lambda_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags                 = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "pool_sync_vpc_access" {
  role       = aws_iam_role.pool_sync.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy" "pool_sync" {
  name = "${var.deployment_name}-brainstore-pool-sync"
  role = aws_iam_role.pool_sync.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowDescribeReaderServices"
        Effect = "Allow"
        Action = "ecs:DescribeServices"
        Resource = [
          local.shared_reader_service_arn,
          local.pool_service_arn_pattern,
        ]
      },
      {
        Sid      = "AllowUpdateReaderPools"
        Effect   = "Allow"
        Action   = "ecs:UpdateService"
        Resource = local.pool_service_arn_pattern
        Condition = {
          ArnLike = {
            "ecs:task-definition" = local.pool_task_definition_pattern
          }
        }
      },
      {
        Sid    = "AllowDescribePoolConfiguration"
        Effect = "Allow"
        Action = [
          "ecs:DescribeTaskDefinition",
          "ecs:DescribeCapacityProviders",
          "autoscaling:DescribeAutoScalingGroups",
          "elasticloadbalancing:DescribeRules",
        ]
        Resource = "*"
      },
      {
        Sid      = "AllowPreparePoolHostCapacity"
        Effect   = "Allow"
        Action   = "autoscaling:SetDesiredCapacity"
        Resource = [for asg in aws_autoscaling_group.pool_host : asg.arn]
      },
      {
        Sid      = "AllowPassReaderRoles"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = [aws_iam_role.task_execution.arn, var.brainstore_iam_role_arn]
        Condition = {
          StringEquals = { "iam:PassedToService" = "ecs-tasks.amazonaws.com" }
        }
      },
    ]
  })
}

resource "aws_cloudwatch_log_group" "pool_sync" {
  name              = "/braintrust/${var.deployment_name}/${local.sync_function_name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
  tags              = local.common_tags
}

resource "aws_lambda_function" "pool_sync" {
  function_name = local.sync_function_name
  role          = aws_iam_role.pool_sync.arn
  s3_bucket     = local.asset_bucket
  s3_key        = trimspace(data.http.pool_deployment_artifact.response_body)
  runtime       = "nodejs22.x"
  architectures = ["arm64"]
  handler       = "index.syncHandler"
  memory_size   = 1024
  # The handler stops waiting at 840 seconds and returns pending pools.
  timeout     = 900
  kms_key_arn = var.kms_key_arn

  environment {
    variables = merge(local.pool_env_vars, {
      PG_URL = local.postgres_url
    })
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.pool_sync.name
  }

  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [var.lambda_security_group_id]
  }

  tags = local.common_tags
  depends_on = [
    aws_iam_role_policy.pool_sync,
    aws_iam_role_policy_attachment.pool_sync_vpc_access,
  ]
}

# The pool sync reads the pools table, so it waits for the database migration.
resource "terraform_data" "database_migration" {
  input = var.database_migration_id
}

# Same two-step pattern as modules/brainstore-deployment/wait.tf: the first
# invocation may return with pools still rolling out, the retry resumes waiting
# for them and must finish with none pending. A sync error fails the invocation.
resource "aws_lambda_invocation" "pool_sync_rollout" {
  function_name = aws_lambda_function.pool_sync.function_name
  qualifier     = "$LATEST"
  input         = jsonencode(local.sync_input)
  # A new sync bundle (e.g. an API-only upgrade) reruns the sync too.
  triggers = {
    function_version = aws_lambda_function.pool_sync.s3_key
  }
  lifecycle {
    postcondition {
      condition     = can(jsondecode(self.result).pending_pools)
      error_message = "Brainstore pool sync returned an unexpected result; API deployment is blocked."
    }
  }
  depends_on = [
    terraform_data.database_migration,
    aws_ecs_cluster_capacity_providers.pools,
  ]
}

resource "aws_lambda_invocation" "pool_sync_retry" {
  function_name = aws_lambda_invocation.pool_sync_rollout.function_name
  qualifier     = aws_lambda_invocation.pool_sync_rollout.qualifier
  input         = jsonencode(local.sync_input)
  lifecycle {
    replace_triggered_by = [aws_lambda_invocation.pool_sync_rollout]
    postcondition {
      condition     = try(length(jsondecode(self.result).pending_pools) == 0, false)
      error_message = "Brainstore pool sync did not complete; API deployment is blocked. Once the pools finish rolling out, rerun the sync with `terraform apply -replace='module.brainstore_pools[0].aws_lambda_invocation.pool_sync_rollout'`."
    }
  }
}

# Pool cron: finishes pool destroys and routing activations, and stops pools
# whose org is no longer eligible.

resource "aws_iam_role" "pool_cron" {
  name                 = "${var.deployment_name}-brainstore-pool-cron"
  assume_role_policy   = data.aws_iam_policy_document.lambda_assume_role.json
  permissions_boundary = var.permissions_boundary_arn
  tags                 = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "pool_cron_vpc_access" {
  role       = aws_iam_role.pool_cron.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy" "pool_cron" {
  name = "${var.deployment_name}-brainstore-pool-cron"
  role = aws_iam_role.pool_cron.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid      = "AllowDestroyPoolServices"
        Effect   = "Allow"
        Action   = ["ecs:DescribeServices", "ecs:DeleteService"]
        Resource = local.pool_service_arn_pattern
      },
      {
        Sid      = "AllowDescribePoolLoadBalancerResources"
        Effect   = "Allow"
        Action   = ["elasticloadbalancing:DescribeRules", "elasticloadbalancing:DescribeTargetGroups"]
        Resource = "*"
      },
      {
        Sid      = "AllowCreatePoolListenerRules"
        Effect   = "Allow"
        Action   = "elasticloadbalancing:CreateRule"
        Resource = [for listener in aws_lb_listener.pools : listener.arn]
      },
      {
        Sid      = "AllowManagePoolListenerRules"
        Effect   = "Allow"
        Action   = ["elasticloadbalancing:ModifyRule", "elasticloadbalancing:DeleteRule"]
        Resource = local.pool_listener_rule_arns
      },
      {
        Sid      = "AllowDeletePoolTargetGroups"
        Effect   = "Allow"
        Action   = "elasticloadbalancing:DeleteTargetGroup"
        Resource = local.pool_target_group_arn_pattern
      },
      ], var.benchmark_runner_image == null ? [] : [
      {
        Sid      = "AllowReleaseExpiredBenchmarkPools"
        Effect   = "Allow"
        Action   = "ecs:UpdateService"
        Resource = local.pool_service_arn_pattern
      },
      {
        Sid      = "AllowReadBenchmarkRunTaskDefinitions"
        Effect   = "Allow"
        Action   = "ecs:DescribeTaskDefinition"
        Resource = "*"
      },
      {
        Sid      = "AllowDescribeSharedReaderService"
        Effect   = "Allow"
        Action   = "ecs:DescribeServices"
        Resource = local.shared_reader_service_arn
      },
    ])
  })
}

resource "aws_cloudwatch_log_group" "pool_cron" {
  name              = "/braintrust/${var.deployment_name}/${local.cron_function_name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
  tags              = local.common_tags
}

resource "aws_lambda_function" "pool_cron" {
  function_name                  = local.cron_function_name
  role                           = aws_iam_role.pool_cron.arn
  s3_bucket                      = local.asset_bucket
  s3_key                         = trimspace(data.http.pool_deployment_artifact.response_body)
  runtime                        = "nodejs22.x"
  architectures                  = ["arm64"]
  handler                        = "index.cronHandler"
  memory_size                    = 1024
  timeout                        = 300
  reserved_concurrent_executions = 1
  kms_key_arn                    = var.kms_key_arn

  environment {
    variables = merge(local.cluster_env_vars, {
      PG_URL                   = local.postgres_url
      SERVICE_TOKEN_SECRET_KEY = var.service_token_secret_key
    }, local.benchmark_env_vars)
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.pool_cron.name
  }

  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [var.lambda_security_group_id]
  }

  tags = local.common_tags
  depends_on = [
    aws_iam_role_policy.pool_cron,
    aws_iam_role_policy_attachment.pool_cron_vpc_access,
    terraform_data.database_migration,
  ]
}

resource "aws_cloudwatch_event_rule" "pool_cron" {
  name                = "${var.deployment_name}-brainstore-pool-cron"
  description         = "Run Brainstore pool maintenance."
  schedule_expression = "rate(5 minutes)"
  tags                = local.common_tags
}

resource "aws_cloudwatch_event_target" "pool_cron" {
  rule      = aws_cloudwatch_event_rule.pool_cron.name
  target_id = "BrainstorePoolCronLambdaTarget"
  arn       = aws_lambda_function.pool_cron.arn
}

resource "aws_lambda_permission" "pool_cron_eventbridge" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.pool_cron.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.pool_cron.arn
}
