locals {
  function_secret_arn      = var.function_secret_keys_secret_arn == null ? var.function_tools_secret_arn : var.function_secret_keys_secret_arn
  service_token_secret_arn = var.service_token_secret_arn == null ? var.function_tools_secret_arn : var.service_token_secret_arn

  api_version_tag = var.api_version_override != null ? var.api_version_override : jsondecode(file("${path.module}/VERSIONS.json"))["api"]
  # Use the plan-known enable flag (not the computed secret ARN) so container/IAM shape stays known during plan.
  observability_enabled = var.internal_observability_enabled
  # Pin the secret version in valueFrom so rotating the key revises the task definition and rolls the service.
  # Format: arn:...:secret:name:json-key:version-stage:version-id
  # Empty json-key = full secret string; empty stage pins by version-id only.
  observability_api_key_value_from = "${var.internal_observability_api_key_secret_arn}:::${var.internal_observability_api_key_secret_version}"

  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)

  nofile_ulimits = [{
    name      = "nofile"
    softLimit = 1048576
    hardLimit = 1048576
  }]

  using_brainstore_writer      = var.brainstore_writer_hostname != null && var.brainstore_writer_hostname != ""
  using_brainstore_fast_reader = var.brainstore_fast_reader_hostname != null && var.brainstore_fast_reader_hostname != ""

  # When both an ACM certificate and a custom domain are provided, the ALB serves
  # HTTPS on 443 and the API URL points at the custom domain so the certificate
  # validates. Otherwise the ALB serves plain HTTP on 80 via its AWS DNS name.
  alb_https_enabled = var.alb_certificate_arn != null && var.alb_custom_domain != null
  alb_listener_port = local.alb_https_enabled ? 443 : 80
  api_ecs_url       = local.alb_https_enabled ? "https://${var.alb_custom_domain}" : "http://${aws_lb.api_ecs.dns_name}"
  internal_api_url  = var.enable_private_dataplane ? "http://${aws_lb.api_ecs.dns_name}:8000" : null
  # Root module resolves override / PrivateLink / CloudFront /v1/proxy.
  # Null or blank omits the variable; api-ts uses the caller proxy URL, which is
  # http://localhost:8000/v1/proxy in this ECS configuration. A quarantine Lambda
  # cannot call that address.
  # Ternary, not &&: trimspace(null) errors even when the null check is false.
  quarantine_proxy_url = (
    var.quarantine_proxy_url == null ? null : (
      trimspace(var.quarantine_proxy_url) != "" ? trimspace(var.quarantine_proxy_url) : null
    )
  )
  unsafe_url_request_mode  = var.unsafe_url_request_mode == null ? "" : trimspace(var.unsafe_url_request_mode)
  url_security_dns_servers = var.url_security_dns_servers == null ? "" : trimspace(var.url_security_dns_servers)
  url_security_allow_cidrs = var.url_security_allow_cidrs == null ? "" : trimspace(var.url_security_allow_cidrs)
  quarantine_proxy_env_vars = local.quarantine_proxy_url != null ? {
    QUARANTINE_PROXY_URL = local.quarantine_proxy_url
  } : {}
  # ECS secrets valueFrom: arn:aws:secretsmanager:...:secret:name:json-key:version-stage:version-id
  # Empty json-key and version-stage with a version-id pins the full secret string.
  redis_url_secret_value_from = "${var.redis_url_secret_arn}:::${var.redis_url_secret_version_id}"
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
  btql_audit_log_env_vars = merge(
    length(var.btql_audit_logs_strict_org_ids) > 0 ? {
      BTQL_AUDIT_LOGS_STRICT_ORG_IDS = join(",", var.btql_audit_logs_strict_org_ids)
    } : {},
    length(var.btql_audit_logs_best_effort_org_ids) > 0 ? {
      BTQL_AUDIT_LOGS_BEST_EFFORT_ORG_IDS = join(",", var.btql_audit_logs_best_effort_org_ids)
    } : {}
  )

  base_env_vars = merge({
    ORG_NAME                                          = var.braintrust_org_name
    PRIMARY_ORG_NAME                                  = var.primary_org_name
    ALLOWED_ORG_IDS                                   = var.allowed_org_ids
    BRAINTRUST_DEPLOYMENT_NAME                        = var.deployment_name
    BRAINTRUST_LEGACY_IDS                             = "true" # emit v3 spans in py+ts sdks. remove this setting when v4 migration is complete
    RESPONSE_BUCKET                                   = var.response_bucket
    CODE_BUNDLE_BUCKET                                = var.code_bundle_bucket
    WHITELISTED_ORIGINS                               = join(",", var.whitelisted_origins)
    OUTBOUND_RATE_LIMIT_WINDOW_MINUTES                = tostring(var.outbound_rate_limit_window_minutes)
    OUTBOUND_RATE_LIMIT_MAX_REQUESTS                  = tostring(var.outbound_rate_limit_max_requests)
    QUARANTINE_FUNCTION_ROLE                          = var.use_quarantine_vpc && var.quarantine_function_role_arn != null ? var.quarantine_function_role_arn : ""
    QUARANTINE_PRIVATE_SUBNET_1_ID                    = var.use_quarantine_vpc ? var.quarantine_vpc_private_subnets[0] : ""
    QUARANTINE_PRIVATE_SUBNET_2_ID                    = var.use_quarantine_vpc ? var.quarantine_vpc_private_subnets[1] : ""
    QUARANTINE_PRIVATE_SUBNET_3_ID                    = var.use_quarantine_vpc ? var.quarantine_vpc_private_subnets[2] : ""
    QUARANTINE_PUB_PRIVATE_VPC_DEFAULT_SECURITY_GROUP = var.use_quarantine_vpc && var.quarantine_lambda_security_group_id != null ? var.quarantine_lambda_security_group_id : ""
    QUARANTINE_PUB_PRIVATE_VPC_ID                     = var.use_quarantine_vpc ? var.quarantine_vpc_id : ""
    BRAINSTORE_ENABLED                                = "true"
    BRAINSTORE_DEFAULT                                = "force"
    BRAINSTORE_URL                                    = "http://${var.brainstore_hostname}:${var.brainstore_port}"
    BRAINSTORE_WRITER_URL                             = local.using_brainstore_writer ? "http://${var.brainstore_writer_hostname}:${var.brainstore_port}" : ""
    BRAINSTORE_REALTIME_WAL_BUCKET                    = var.brainstore_s3_bucket_name != null ? var.brainstore_s3_bucket_name : ""
    BRAINSTORE_INSERT_ROW_REFS                        = "true"
    CONTROL_PLANE_TELEMETRY                           = var.monitoring_telemetry
    TELEMETRY_DISABLE_AGGREGATION                     = tostring(var.disable_billing_telemetry_aggregation)
    TELEMETRY_LOG_LEVEL                               = var.billing_telemetry_log_level
    INSERT_LOGS2                                      = "true"
    NODE_MEMORY_PERCENT                               = "80"
    AI_PROXY_FN_URL                                   = "http://127.0.0.1:8000"
    BRAINSTORE_DISABLE_ETL_LOOP                       = "true"
    DISABLE_ASYNC_SCORING                             = "false"
    DISABLE_ATTACHMENT_OPTIMIZATION                   = "false"
    ENABLE_DEEP_SEARCH_LOGGING                        = "false"
    ENABLE_CLOUDWATCH_METRICS                         = "true"
    ENABLE_RUNTIME_METRICS                            = "false"
    AUTOMATION_CRON_MAX_CONCURRENCY                   = "0"
    DISABLE_LOCAL_BACKGROUND_LOOPS                    = "true"
    TS_API_HOST                                       = "0.0.0.0"
    TS_API_PORT                                       = "8000"
    PROXY_URL                                         = "http://127.0.0.1:8000/v1/proxy"
    TS_API_ASYNC_SCORING_PROXY_URL                    = "http://127.0.0.1:8000"
    },
    local.quarantine_proxy_env_vars,
    local.url_security_env_vars,
    local.btql_audit_log_env_vars,
    var.brainstore_automation_writer_hostname != null && var.brainstore_automation_writer_hostname != "" ? {
      BRAINSTORE_AUTOMATION_WRITER_URL = "http://${var.brainstore_automation_writer_hostname}:${var.brainstore_port}"
    } : {},
    local.using_brainstore_fast_reader ? {
      BRAINSTORE_FAST_READER_URL           = "http://${var.brainstore_fast_reader_hostname}:${var.brainstore_port}"
      BRAINSTORE_FAST_READER_QUERY_SOURCES = "summaryPaginatedObjectViewer [realtime],summaryPaginatedObjectViewer,a602c972-1843-4ee1-b6bc-d3c1075cd7e7,traceQueryFn-id,traceQueryFn-rootSpanId,fullSpanQueryFn-root_span_id,fullSpanQueryFn-id"
    } : {},
    var.brainstore_wal_footer_version != "" ? {
      BRAINSTORE_WAL_FOOTER_VERSION = var.brainstore_wal_footer_version
    } : {},
    var.skip_pg_for_brainstore_objects != "" ? {
      SKIP_PG_FOR_BRAINSTORE_OBJECTS = var.skip_pg_for_brainstore_objects
    } : {},
    (var.brainstore_wal_footer_version != "" || var.skip_pg_for_brainstore_objects != "") ? {
      BRAINSTORE_WAL_USE_EFFICIENT_FORMAT = "true"
    } : {},
    # Attachments bucket, wired into all API services when configured. Omitted
    # when unconfigured so the app falls back to its default behavior.
    var.attachment_bucket_name != null ? {
      ATTACHMENT_BUCKET = var.attachment_bucket_name
    } : {},
    var.brainstore_etl_batch_size != null ? {
      BRAINSTORE_BACKFILL_HISTORICAL_BATCH_SIZE = tostring(var.brainstore_etl_batch_size)
    } : {},
    local.observability_enabled && trimspace(var.internal_observability_trace_disabled_plugins) != "" ? {
      DD_TRACE_DISABLED_PLUGINS = var.internal_observability_trace_disabled_plugins
    } : {},
  )

  merged_env_vars = merge(local.base_env_vars, var.extra_env_vars)

  task_private_subnet_ids = length(var.task_private_subnet_ids) > 0 ? var.task_private_subnet_ids : var.private_subnet_ids

  api_service_names = ["braintrust-api", "braintrust-api-ingest", "braintrust-api-background"]

  api_log_group_names = {
    "braintrust-api"            = aws_cloudwatch_log_group.braintrust_api.name
    "braintrust-api-ingest"     = aws_cloudwatch_log_group.braintrust_api_ingest.name
    "braintrust-api-background" = aws_cloudwatch_log_group.braintrust_api_background.name
  }

  gateway_usage_verifier_is_secret = contains([for secret in var.extra_secrets : secret.name], "GATEWAY_USAGE_SIGNING_PUBLIC_KEY")
  api_service_configured_env_vars = {
    for service_name in local.api_service_names :
    service_name => merge(local.merged_env_vars, lookup(var.extra_env_vars_by_service, service_name, {}), var.managed_env_vars)
  }

  api_service_env_vars = {
    for service_name, env_vars in local.api_service_configured_env_vars :
    service_name => merge(env_vars,
      var.gateway_usage_verifier != null && !local.gateway_usage_verifier_is_secret ? {
        GATEWAY_USAGE_SIGNING_PUBLIC_KEY = join(",", distinct(compact(concat(
          [for key in try(split(",", env_vars["GATEWAY_USAGE_SIGNING_PUBLIC_KEY"]), []) : trimspace(key)],
          [var.gateway_usage_verifier.managed_public_key],
        ))))
        } : {}, {
        OTEL_SERVICE_NAME                  = service_name
        CLOUDWATCH_METRICS_SERVICE_NAME    = service_name
        CLOUDWATCH_METRICS_DEPLOYMENT_NAME = var.deployment_name
        }, service_name == "braintrust-api-background" && var.enable_voice_sessions ? {
        VOICE_SESSION_WS_BASE_URL = var.voice_session_ws_base_url
    } : {})
  }

  api_container_depends_on = [
    for dep in [
      {
        containerName = "log-router"
        condition     = "START"
      },
      {
        containerName = "datadog-agent"
        condition     = "START"
      }
    ] : dep if local.observability_enabled
  ]

  api_container_base = merge({
    name      = "api"
    image     = "${var.container_image_repository}:${local.api_version_tag}"
    essential = true
    ulimits   = local.nofile_ulimits
    linuxParameters = {
      initProcessEnabled = true
    }
    portMappings = [
      {
        containerPort = 8000
        hostPort      = 8000
        protocol      = "tcp"
      }
    ]
    secrets = concat(
      [
        {
          name      = "FUNCTION_SECRET_KEY"
          valueFrom = local.function_secret_arn
        },
        {
          name      = "PG_URL"
          valueFrom = var.database_url_secret_arn
        },
        {
          name      = "REDIS_URL"
          valueFrom = local.redis_url_secret_value_from
        },
        {
          name      = "SERVICE_TOKEN_SECRET_KEY"
          valueFrom = local.service_token_secret_arn
        }
      ],
      [{
        name      = "BRAINSTORE_LICENSE_KEY"
        valueFrom = "${var.brainstore_license_key_secret_arn}:::${var.brainstore_license_key_secret_version}"
      }],
      var.custom_ca_bundle_secret_arn == null ? [] : [
        {
          name      = "BRAINTRUST_CUSTOM_CA_BUNDLE"
          valueFrom = var.custom_ca_bundle_secret_arn
        }
      ],
      var.extra_secrets,
    )
    healthCheck = {
      command = [
        "CMD-SHELL",
        "curl --silent --fail --output /dev/null --max-time 5 --write-out '{\"msg\":\"API health check result\",\"event\":\"ecs_health_check\",\"curl\":%%{json}}\\n' http://localhost:8000/ >> /proc/1/fd/1"
      ]
      interval    = 30
      retries     = 3
      startPeriod = 10
      timeout     = 6
    }
    mountPoints    = []
    systemControls = []
    volumesFrom    = []
    }, local.gateway_usage_verifier_is_secret && try(var.gateway_usage_verifier.uses_managed_signer, false) ? {
    # ECS injects the existing verifier before startup. Compose the API's key list
    # in the container so Terraform never reads the caller's secret.
    entryPoint = [
      "/bin/sh", "-ec", trimspace(<<-EOT
        existing="$${GATEWAY_USAGE_SIGNING_PUBLIC_KEY:-}"
        managed="$1"
        shift
        if [ -n "$existing" ]; then
          export GATEWAY_USAGE_SIGNING_PUBLIC_KEY="$existing,$managed"
        else
          export GATEWAY_USAGE_SIGNING_PUBLIC_KEY="$managed"
        fi
        exec ./docker_entrypoint_loader.sh python docker_entrypoint.py "$@"
      EOT
      ), "gateway-usage-verifier", var.gateway_usage_verifier.managed_public_key
    ]
  } : {})

  api_log_configurations = {
    for service_name in local.api_service_names :
    service_name => jsondecode(local.observability_enabled ? jsonencode({
      logDriver = "awsfirelens"
      options = {
        Name           = "datadog"
        Host           = "http-intake.logs.${var.internal_observability_region}.datadoghq.com"
        TLS            = "on"
        provider       = "ecs"
        dd_service     = service_name
        dd_source      = "nodejs"
        dd_message_key = "msg"
        dd_tags        = "env:${var.internal_observability_env_name}"
        compress       = "gzip"
      }
      secretOptions = [
        {
          name      = "apikey"
          valueFrom = local.observability_api_key_value_from
        }
      ]
      }) : jsonencode({
      logDriver = "awslogs"
      options = {
        awslogs-group         = local.api_log_group_names[service_name]
        awslogs-region        = data.aws_region.current.region
        awslogs-stream-prefix = service_name
      }
    }))
  }

  observability_log_groups = local.api_log_group_names

  observability_sidecars = {
    for service_name in local.api_service_names :
    service_name => [
      for sidecar in [
        {
          name           = "log-router"
          essential      = true
          image          = "public.ecr.aws/aws-observability/aws-for-fluent-bit:3.5.3"
          user           = "0"
          environment    = []
          mountPoints    = []
          portMappings   = []
          systemControls = []
          volumesFrom    = []
          firelensConfiguration = {
            type = "fluentbit"
            options = {
              enable-ecs-log-metadata = "true"
              config-file-type        = "file"
              config-file-value       = "/fluent-bit/configs/parse-json.conf"
            }
          }
          logConfiguration = {
            logDriver = "awslogs"
            options = {
              awslogs-group         = local.observability_log_groups[service_name]
              awslogs-region        = data.aws_region.current.region
              awslogs-stream-prefix = "log-router"
            }
          }
          memoryReservation = 50
        },
        {
          name           = "datadog-agent"
          essential      = true
          image          = "public.ecr.aws/datadog/agent:7"
          mountPoints    = []
          portMappings   = []
          systemControls = []
          volumesFrom    = []
          logConfiguration = {
            logDriver = "awslogs"
            options = {
              awslogs-group         = local.observability_log_groups[service_name]
              awslogs-region        = data.aws_region.current.region
              awslogs-stream-prefix = "datadog-agent"
            }
          }
          environment = [
            {
              name  = "ECS_FARGATE"
              value = "true"
            },
            {
              name  = "DD_SITE"
              value = "${var.internal_observability_region}.datadoghq.com"
            },
            {
              name  = "DD_ENV"
              value = var.internal_observability_env_name
            },
            {
              name  = "DD_SERVICE"
              value = service_name
            },
            {
              name  = "DD_VERSION"
              value = local.api_version_tag
            },
            {
              name  = "DD_PROCESS_AGENT_ENABLED"
              value = "true"
            },
            {
              name  = "DD_OTLP_CONFIG_RECEIVER_PROTOCOLS_HTTP_ENDPOINT"
              value = "0.0.0.0:4318"
            }
          ]
          secrets = [
            {
              name      = "DD_API_KEY"
              valueFrom = local.observability_api_key_value_from
            }
          ]
          healthCheck = {
            command     = ["CMD-SHELL", "agent health"]
            interval    = 30
            retries     = 3
            startPeriod = 15
            timeout     = 5
          }
        }
      ] : sidecar if local.observability_enabled
    ]
  }

  api_container_definitions = {
    for service_name in local.api_service_names :
    service_name => jsonencode(concat([
      merge(local.api_container_base, {
        dependsOn        = local.api_container_depends_on
        logConfiguration = local.api_log_configurations[service_name]
        environment = [
          for key in sort(keys(local.api_service_env_vars[service_name])) : {
            name  = key
            value = local.api_service_env_vars[service_name][key]
          }
        ]
      }, service_name == "braintrust-api-background" && var.enable_voice_sessions ? { stopTimeout = 120 } : {})
    ], local.observability_sidecars[service_name]))
  }

  valid_fargate_memory_by_cpu = {
    "256"   = [512, 1024, 2048]
    "512"   = [1024, 2048, 3072, 4096]
    "1024"  = [2048, 3072, 4096, 5120, 6144, 7168, 8192]
    "2048"  = [for value in range(4096, 16385, 1024) : value]
    "4096"  = [for value in range(8192, 30721, 1024) : value]
    "8192"  = [for value in range(16384, 61441, 4096) : value]
    "16384" = [for value in range(32768, 122881, 8192) : value]
  }

  api_event_loop_delay_configs = {
    "braintrust-api"            = var.braintrust_api_event_loop_delay_autoscaling
    "braintrust-api-ingest"     = var.braintrust_api_ingest_event_loop_delay_autoscaling
    "braintrust-api-background" = var.braintrust_api_background_event_loop_delay_autoscaling
  }

  event_loop_delay_alarm_thresholds = {
    for service_name, config in local.api_event_loop_delay_configs :
    service_name => config.steps[0].threshold_ms
  }

  event_loop_delay_step_adjustments = {
    for service_name, config in local.api_event_loop_delay_configs : service_name => [
      for idx, step in config.steps : {
        lower_bound = step.threshold_ms - config.steps[0].threshold_ms
        upper_bound = idx < length(config.steps) - 1 ? (
          config.steps[idx + 1].threshold_ms - config.steps[0].threshold_ms
        ) : null
        scaling_adjustment = step.scaling_adjustment
      }
    ]
  }
}

data "aws_region" "current" {}
