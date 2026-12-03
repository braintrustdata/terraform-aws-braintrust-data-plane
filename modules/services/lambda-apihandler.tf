locals {
  api_handler_base_function_name = "APIHandler"
  api_handler_function_name      = "${var.deployment_name}-${local.api_handler_base_function_name}"
  api_handler_original_handler   = "index.handler"
  unsafe_url_request_mode        = var.unsafe_url_request_mode == null ? "" : trimspace(var.unsafe_url_request_mode)
  url_security_dns_servers       = var.url_security_dns_servers == null ? "" : trimspace(var.url_security_dns_servers)
  url_security_allow_cidrs       = var.url_security_allow_cidrs == null ? "" : trimspace(var.url_security_allow_cidrs)
  url_security_env_vars = merge(
    local.unsafe_url_request_mode != "" ? {
      BRAINTRUST_UNSAFE_URL_REQUEST_MODE = local.unsafe_url_request_mode
    } : {},
    local.url_security_dns_servers != "" ? {
      BRAINTRUST_URL_SECURITY_DNS_SERVERS = local.url_security_dns_servers
    } : {},
    local.url_security_allow_cidrs != "" ? {
      BRAINTRUST_URL_SECURITY_ALLOW_CIDRS = local.url_security_allow_cidrs
    } : {}
  )
  redis_extra_env_vars = var.use_redis_replication_group ? {
    REDIS_URL = local.redis_url
  } : {}

  # Shared between the AI Proxy and API Handler
  api_common_env_vars = merge({
    ORG_NAME                   = var.braintrust_org_name
    PRIMARY_ORG_NAME           = var.primary_org_name
    ALLOWED_ORG_IDS            = var.allowed_org_ids
    BRAINTRUST_DEPLOYMENT_NAME = var.deployment_name
    API_DEPLOYMENT_TYPE        = "lambda" # reported as deployment_type by the API /version endpoint and api.status.env metric
    BRAINTRUST_LEGACY_IDS      = "true"   # emit v3 spans in py+ts sdks. remove this setting when v4 migration is complete

    PG_URL             = local.postgres_url
    REDIS_HOST         = var.redis_host
    REDIS_PORT         = var.redis_port
    RESPONSE_BUCKET    = local.lambda_responses_bucket_id
    CODE_BUNDLE_BUCKET = local.code_bundle_bucket_id

    WHITELISTED_ORIGINS                = join(",", var.whitelisted_origins)
    OUTBOUND_RATE_LIMIT_WINDOW_MINUTES = var.outbound_rate_limit_window_minutes
    OUTBOUND_RATE_LIMIT_MAX_REQUESTS   = var.outbound_rate_limit_max_requests

    QUARANTINE_INVOKE_ROLE                            = var.use_quarantine_vpc && var.quarantine_invoke_role_arn != null ? var.quarantine_invoke_role_arn : ""
    QUARANTINE_FUNCTION_ROLE                          = var.use_quarantine_vpc && var.quarantine_function_role_arn != null ? var.quarantine_function_role_arn : ""
    QUARANTINE_PRIVATE_SUBNET_1_ID                    = var.use_quarantine_vpc ? var.quarantine_vpc_private_subnets[0] : ""
    QUARANTINE_PRIVATE_SUBNET_2_ID                    = var.use_quarantine_vpc ? var.quarantine_vpc_private_subnets[1] : ""
    QUARANTINE_PRIVATE_SUBNET_3_ID                    = var.use_quarantine_vpc ? var.quarantine_vpc_private_subnets[2] : ""
    QUARANTINE_PUB_PRIVATE_VPC_DEFAULT_SECURITY_GROUP = var.use_quarantine_vpc && var.quarantine_lambda_security_group_id != null ? var.quarantine_lambda_security_group_id : ""
    QUARANTINE_PUB_PRIVATE_VPC_ID                     = var.use_quarantine_vpc ? var.quarantine_vpc_id : ""

    FUNCTION_SECRET_KEY = var.function_tools_secret_key

    BRAINSTORE_ENABLED             = var.brainstore_enabled
    BRAINSTORE_DEFAULT             = var.brainstore_default
    BRAINSTORE_URL                 = local.brainstore_url
    BRAINSTORE_WRITER_URL          = local.brainstore_writer_url
    BRAINSTORE_REALTIME_WAL_BUCKET = local.brainstore_s3_bucket
    BRAINSTORE_INSERT_ROW_REFS     = "true"

    CONTROL_PLANE_TELEMETRY       = var.monitoring_telemetry
    TELEMETRY_DISABLE_AGGREGATION = var.disable_billing_telemetry_aggregation
    TELEMETRY_LOG_LEVEL           = var.billing_telemetry_log_level

    SERVICE_TOKEN_SECRET_KEY = var.service_token_secret_key == null ? var.function_tools_secret_key : var.service_token_secret_key
    CRON_OVERRIDE_SECRET_KEY = random_password.service_token_secret_key.result
    }, var.brainstore_enabled && var.brainstore_automation_writer_hostname != null && var.brainstore_automation_writer_hostname != "" ? {
    BRAINSTORE_AUTOMATION_WRITER_URL = "http://${var.brainstore_automation_writer_hostname}:${var.brainstore_port}"
  } : {}, local.url_security_env_vars, local.redis_extra_env_vars)
  api_fast_reader_env_vars = local.using_brainstore_fast_reader ? {
    BRAINSTORE_FAST_READER_URL           = local.brainstore_fast_reader_url
    BRAINSTORE_FAST_READER_QUERY_SOURCES = join(",", local.default_fast_reader_query_sources)
  } : {}
  btql_audit_log_env_vars = merge(
    length(var.btql_audit_logs_strict_org_ids) > 0 ? {
      BTQL_AUDIT_LOGS_STRICT_ORG_IDS = join(",", var.btql_audit_logs_strict_org_ids)
    } : {},
    length(var.btql_audit_logs_best_effort_org_ids) > 0 ? {
      BTQL_AUDIT_LOGS_BEST_EFFORT_ORG_IDS = join(",", var.btql_audit_logs_best_effort_org_ids)
    } : {}
  )
  # There env vars are specific to the API Handler. Don't add env vars here if you need them for the AI Proxy as well.
  api_handler_specific_env_vars = merge(
    {
      AI_PROXY_FN_ARN      = one(aws_lambda_function.ai_proxy[*].arn)
      AI_PROXY_FN_URL      = one(aws_lambda_function_url.ai_proxy[*].function_url)
      AI_PROXY_INVOKE_ROLE = one(aws_iam_role.ai_proxy_invoke_role[*].arn)
      CATCHUP_ETL_ARN      = aws_lambda_function.catchup_etl.arn
      INSERT_LOGS2         = "true"
    },
    var.brainstore_wal_footer_version != "" ? {
      BRAINSTORE_WAL_FOOTER_VERSION = var.brainstore_wal_footer_version
    } : {},
    var.skip_pg_for_brainstore_objects != "" ? {
      SKIP_PG_FOR_BRAINSTORE_OBJECTS = var.skip_pg_for_brainstore_objects
    } : {},
    (var.brainstore_wal_footer_version != "" || var.skip_pg_for_brainstore_objects != "") ? {
      BRAINSTORE_WAL_USE_EFFICIENT_FORMAT = "true"
    } : {},
    # Attachments bucket is wired into the API Handler during the transition
    # phase (Lambda handler + ECS API coexisting). Omitted when unconfigured.
    var.attachment_bucket_name != null ? {
      ATTACHMENT_BUCKET = var.attachment_bucket_name
    } : {},
    local.btql_audit_log_env_vars
  )
}

resource "aws_lambda_function" "api_handler" {
  count = var.enable_ecs_api ? 0 : 1

  # Require the DB migrations to be run before the API handler is deployed
  depends_on = [aws_lambda_invocation.invoke_database_migration, terraform_data.brainstore_deployment]

  function_name                  = local.api_handler_function_name
  s3_bucket                      = local.lambda_s3_bucket
  s3_key                         = local.lambda_versions[local.api_handler_base_function_name]
  role                           = var.api_handler_role_arn
  handler                        = local.observability_enabled ? local.nodejs_datadog_handler : local.api_handler_original_handler
  runtime                        = "nodejs22.x"
  memory_size                    = var.api_handler_memory_limit
  reserved_concurrent_executions = var.api_handler_reserved_concurrent_executions
  timeout                        = 600
  publish                        = true
  architectures                  = ["arm64"]
  kms_key_arn                    = var.kms_key_arn

  logging_config {
    log_format = local.observability_enabled ? "JSON" : "Text"
    log_group  = "/braintrust/${var.deployment_name}/${local.api_handler_function_name}"
  }

  layers = concat(
    [local.duckdb_nodejs_arm64_layer_arn],
    local.observability_enabled ? [local.datadog_node_layer_arn, local.datadog_extension_arm_layer_arn] : []
  )

  ephemeral_storage {
    size = 4096
  }

  environment {
    variables = merge(
      local.api_common_env_vars,
      local.api_fast_reader_env_vars,
      local.api_handler_specific_env_vars,
      var.extra_env_vars.APIHandler,
      var.gateway_url != null ? { GATEWAY_URL = var.gateway_url } : {},
      local.observability_enabled ? merge(local.datadog_env_vars, {
        DD_SERVICE        = local.api_handler_base_function_name
        DD_LAMBDA_HANDLER = local.api_handler_original_handler
      }) : {}
    )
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

resource "aws_lambda_provisioned_concurrency_config" "api_handler_live" {
  count                             = !var.enable_ecs_api && var.api_handler_provisioned_concurrency > 0 ? 1 : 0
  function_name                     = aws_lambda_function.api_handler[0].function_name
  provisioned_concurrent_executions = var.api_handler_provisioned_concurrency
  qualifier                         = aws_lambda_alias.api_handler_live[0].name
}

resource "aws_lambda_alias" "api_handler_live" {
  count = var.enable_ecs_api ? 0 : 1

  name             = "live"
  function_name    = aws_lambda_function.api_handler[0].function_name
  function_version = aws_lambda_function.api_handler[0].version
}

resource "aws_iam_role" "ai_proxy_invoke_role" {
  count = var.enable_ecs_api ? 0 : 1

  name = "${var.deployment_name}-AIProxyInvokeRole"
  assume_role_policy = jsonencode({ # nosemgrep
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          AWS = var.api_handler_role_arn
        }
      }
    ]
    Version = "2012-10-17"
  })

  permissions_boundary = var.permissions_boundary_arn

  tags = local.iam_tags
}

resource "aws_iam_role_policy" "ai_proxy_invoke_policy" {
  count = var.enable_ecs_api ? 0 : 1

  name = "AIProxyInvokeRolePolicy"
  role = aws_iam_role.ai_proxy_invoke_role[0].id
  policy = jsonencode({ # nosemgrep
    Statement = [
      {
        Action   = "lambda:InvokeFunction"
        Effect   = "Allow"
        Resource = [aws_lambda_function.ai_proxy[0].arn]
      }
    ]
    Version = "2012-10-17"
  })
}

resource "aws_iam_role_policies_exclusive" "ai_proxy_invoke_role" {
  count = var.enable_ecs_api ? 0 : 1

  role_name    = aws_iam_role.ai_proxy_invoke_role[0].name
  policy_names = [aws_iam_role_policy.ai_proxy_invoke_policy[0].name]
}
