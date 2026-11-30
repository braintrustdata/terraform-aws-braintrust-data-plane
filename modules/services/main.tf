locals {
  # Lambdas receive these values in FUNCTION_SECRET_KEY and SERVICE_TOKEN_SECRET_KEY.
  # An ARN is fetched with GetSecretValue on first use in the sandbox. A null ARN
  # keeps the legacy inline secret string.
  function_secret_key_env        = var.function_secret_arn != null ? var.function_secret_arn : var.function_tools_secret_key
  service_token_secret_key_env   = var.service_token_secret_arn != null ? var.service_token_secret_arn : var.function_tools_secret_key
  api_encryption_secret_arns     = distinct(compact([var.function_secret_arn, var.service_token_secret_arn]))
  cron_encryption_secret_arns    = distinct(compact([var.function_secret_arn, var.service_token_secret_arn]))
  billing_encryption_secret_arns = var.service_token_secret_arn == null ? [] : [var.service_token_secret_arn]

  # Lambdas can only be deployed from s3 buckets in the same region. These are
  # the regions where we currently host our lambda code.
  # Contact support if you need a new region to be supported.
  supported_regions = [
    "ap-northeast-1",
    "ap-south-1",
    "ap-southeast-2",
    "ca-central-1",
    "eu-central-1",
    "eu-west-1",
    "eu-west-2",
    "eu-west-3",
    "sa-east-1",
    "us-east-1",
    "us-east-2",
    "us-west-2",
  ]
  lambda_s3_bucket = "braintrust-assets-${data.aws_region.current.region}"
  lambda_names = concat(
    ["AIProxy", "APIHandler", "MigrateDatabaseFunction", "QuarantineWarmupFunction", "CatchupETL", "BillingCron", "AutomationCron"],
    var.enable_quarantine_pruner ? ["QuarantinePrunerFunction"] : []
  )

  observability_enabled           = nonsensitive(var.internal_observability_api_key != null && var.internal_observability_api_key != "")
  datadog_node_layer_arn          = "arn:aws:lambda:${data.aws_region.current.region}:464622532012:layer:Datadog-Node22-x:142"
  datadog_extension_arm_layer_arn = "arn:aws:lambda:${data.aws_region.current.region}:464622532012:layer:Datadog-Extension-ARM:90"
  datadog_python_layer_arn        = "arn:aws:lambda:${data.aws_region.current.region}:464622532012:layer:Datadog-Python313:118"
  datadog_extension_layer_arn     = "arn:aws:lambda:${data.aws_region.current.region}:464622532012:layer:Datadog-Extension:70"
  nodejs_datadog_handler          = "/opt/nodejs/node_modules/datadog-lambda-js/handler.handler"
  python_datadog_handler          = "datadog_lambda.handler.handler"
  datadog_env_vars = merge({
    DD_SITE            = "${var.internal_observability_region}.datadoghq.com"
    DD_API_KEY         = var.internal_observability_api_key != null ? var.internal_observability_api_key : ""
    DD_ENV             = var.internal_observability_env_name
    DD_VERSION         = local.lambda_version_tag
    DD_TAGS            = "braintrustdeploymentname:${var.deployment_name}"
    OTLP_HTTP_ENDPOINT = "http://localhost:4318"
    },
    trimspace(var.internal_observability_trace_disabled_plugins) != "" ? {
      DD_TRACE_DISABLED_PLUGINS = var.internal_observability_trace_disabled_plugins
    } : {}
  )

  # Extract bucket IDs from ARNs (format: arn:aws:s3:::bucket-name)
  code_bundle_bucket_id      = split(":::", var.code_bundle_bucket_arn)[1]
  lambda_responses_bucket_id = split(":::", var.lambda_responses_bucket_arn)[1]

  # The Lambda code and its DuckDB layer are published under the same release tag.
  lambda_version_tag            = var.lambda_version_tag_override != null ? var.lambda_version_tag_override : jsondecode(file("${path.module}/VERSIONS.json"))["lambda_version_tag"]
  duckdb_nodejs_arm64_layer_arn = aws_lambda_layer_version.duckdb_node_api.arn

  lambda_versions = {
    for lambda in local.lambda_names :
    lambda => trimspace(data.http.lambda_versions[lambda].response_body)
  }

  # urlencode uses query-string encoding for spaces; PostgreSQL URIs require %20.
  postgres_url = "postgres://${replace(urlencode(var.postgres_username), "+", "%20")}:${replace(urlencode(var.postgres_password), "+", "%20")}@${var.postgres_host}:${var.postgres_port}/postgres"

  # Single source of truth for the Redis URL rendered into Lambda env vars.
  # Replication groups require TLS (rediss://) and an auth token; the legacy
  # cluster uses a plaintext connection with no token.
  redis_url = (
    var.use_redis_replication_group
    ? "rediss://:${var.redis_auth_token}@${var.redis_host}:${var.redis_port}"
    : "redis://${var.redis_host}:${var.redis_port}"
  )
  using_brainstore_writer      = var.brainstore_writer_hostname != null && var.brainstore_writer_hostname != ""
  using_brainstore_fast_reader = var.brainstore_fast_reader_hostname != null && var.brainstore_fast_reader_hostname != ""
  brainstore_url               = var.brainstore_enabled ? "http://${var.brainstore_hostname}:${var.brainstore_port}" : ""
  brainstore_writer_url        = var.brainstore_enabled && local.using_brainstore_writer ? "http://${var.brainstore_writer_hostname}:${var.brainstore_port}" : ""
  brainstore_fast_reader_url   = var.brainstore_enabled && local.using_brainstore_fast_reader ? "http://${var.brainstore_fast_reader_hostname}:${var.brainstore_port}" : ""
  brainstore_s3_bucket         = var.brainstore_enabled ? var.brainstore_s3_bucket_name : ""
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
  # Marks IAM this module owns. Merged last so callers can't override it.
  iam_tags = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })

  default_fast_reader_query_sources = [
    "summaryPaginatedObjectViewer [realtime]",
    "summaryPaginatedObjectViewer",
    "a602c972-1843-4ee1-b6bc-d3c1075cd7e7",
    "traceQueryFn-id",
    "traceQueryFn-rootSpanId",
    "fullSpanQueryFn-root_span_id",
    "fullSpanQueryFn-id"
  ]
}

# Data source for dynamic lambda version lookups
data "http" "lambda_versions" {
  for_each = toset(local.lambda_names)

  url = "https://${local.lambda_s3_bucket}.s3.${data.aws_region.current.region}.amazonaws.com/lambda/${each.value}/version-${local.lambda_version_tag}"

  # External S3 lookups are otherwise a single attempt with no backoff, so a
  # transient network blip (connection reset) fails the whole plan. Retry.
  retry {
    attempts     = 5
    min_delay_ms = 500
    max_delay_ms = 5000
  }
  request_timeout_ms = 10000

  lifecycle {
    postcondition {
      condition     = self.status_code < 400
      error_message = "Failed to fetch lambda version for ${each.value}: HTTP ${self.status_code}."
    }
  }
}

data "aws_region" "current" {
  lifecycle {
    postcondition {
      condition     = contains(local.supported_regions, self.region)
      error_message = "Region must be one of: ${join(", ", local.supported_regions)}. Contact support if you need a new region to be supported."
    }
  }
}

data "aws_caller_identity" "current" {}
