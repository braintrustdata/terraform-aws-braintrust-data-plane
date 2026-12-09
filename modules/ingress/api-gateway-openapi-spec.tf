# The API Gateway OpenAPI Spec
# All new paths should be added manually here.
locals {
  snippet_api_json_method = {
    consumes = ["application/json"]
    produces = ["application/json"]
    responses = {
      "200" = {
        description = "200 response"
        schema = {
          title = "Empty Schema"
          type  = "object"
        }
      }
    }
    x-amazon-apigateway-integration = local.snippet_api_gateway_integration
  }
  snippet_api_json_text_method = merge(local.snippet_api_json_method, {
    consumes = ["application/json", "text/plain"]
  })
  snippet_api_gateway_integration = {
    # This local is evaluated even when API Gateway is not created. The placeholder
    # ARN is unused in that case; the REST API that consumes this spec has count 0.
    "uri"                 = "arn:aws:apigateway:${data.aws_region.current.region}:lambda:path/2015-03-31/functions/${coalesce(var.api_handler_function_arn, "arn:aws:lambda:us-east-1:000000000000:function:unused")}/invocations"
    "type"                = "aws_proxy"
    "httpMethod"          = "POST"
    "contentHandling"     = "CONVERT_TO_TEXT"
    "passthroughBehavior" = "when_no_match"
    "responses" = {
      "default" = {
        "statusCode" = "200"
      }
    }
  }

  # OpenAPI spec for API Gateway
  api_gateway_openapi_spec = {
    openapi = "3.0.1"

    info = {
      title   = "${var.deployment_name}-API"
      version = "1.0"
    }

    schemes = ["https"]

    paths = {
      "/" = {
        get = local.snippet_api_json_text_method
      }
      "/api/{object_type}" = {
        for method in ["get", "options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/api/{object_type}/{action}" = {
        for method in ["get", "options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "action"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/attachment" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/attachment/status" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/disable" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/enable" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/optimize" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/run" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/status" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/status/object/{object_id}" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/backfill/status/object/{object_id}/segment-counts" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/backfill/status/object/{object_id}/metric-columnstore-artifacts" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/backfill/status/project/{project_id}" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "project_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/backfill/track" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/get" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/get-cursors" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/reset-cursors" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/get-object-cursors" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/execute" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/upsert-object-cursor" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/diagnostics" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/automation/schedule-retry" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/object-data-exists" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/object-metadata-exists" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/segment/{segment_id}" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "segment_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/recently-updated-objects-processing-lag" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/storage-settings/object/{object_id}" = {
        for method in ["get", "options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/storage-settings/object/{object_id}/backfill" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/storage-settings/object/{object_id}/status" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/locks-snapshot" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/locks-delete" = {
        for method in ["post", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/segment-flags" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/broadcast-key" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/btql" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/btql/async" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/btql/async/{automation_id}" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "automation_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/btql/async/{automation_id}/result" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "automation_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/btql/async/{automation_id}/cancel" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "automation_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/crud/base_experiments" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/dashboard/sections/list" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/dataset-summary" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/db-health" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/experiment-comparison2" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/flush-object-cache" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/flush-org-object-cache" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/project_secret" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/topic-map-report-url" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/function-env/{object_type}/{object_id}" = {
        for method in ["delete", "get", "options", "patch", "post", "put"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/insert-functions" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs2" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs3" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs3/overflow" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/patterns/reopen" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs-migration/status" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/logs-migration/run-batch" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs-migration/update-state" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs-migration/update-cursor-sequence-id" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/logs-acl/{object_type}/{object_id}/{sub_object_id}" = {
        for method in ["get", "options", "put"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "sub_object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/sysadmin/{op}" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "op"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/migration-status" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/migration-version" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/otel/v1/traces" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          consumes = ["application/json", "application/x-protobuf"]
        })
      }
      "/otel/v1/logs" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          consumes = ["application/json", "application/x-protobuf"]
        })
      }
      "/otel/v1/metrics" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          consumes = ["application/x-protobuf"]
        })
      }
      "/ping" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/proxy-url" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/realtime-url" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/usage" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/v1" = {
        for method in ["get", "options"] : method => local.snippet_api_json_method
      }
      "/v1/function" = {
        for method in ["get", "options", "post", "put"] : method => local.snippet_api_json_method
      }
      "/v1/function/{id}" = {
        for method in ["delete", "get", "options", "patch"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/insert" = {
        for method in ["options", "post"] : method => local.snippet_api_json_method
      }
      "/v1/prompt" = {
        for method in ["get", "options", "post", "put"] : method => local.snippet_api_json_method
      }
      "/v1/prompt/{id}" = {
        for method in ["delete", "get", "options", "patch"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}" = {
        for method in ["get", "options", "post", "put"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}" = {
        for method in ["delete", "get", "options", "patch", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}/feedback" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}/fetch" = {
        for method in ["get", "options", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}/insert" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}/restore" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}/restore/preview" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      # Serves /v1/project/{project_id}/simulated_user. A literal /v1/project
      # resource here could shadow /v1/{object_type} for project requests.
      "/v1/{object_type}/{id}/simulated_user" = {
        for method in ["get", "options", "post"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}/simulated_user/{simulated_user_id}" = {
        for method in ["delete", "get", "options", "patch"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "simulated_user_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/v1/{object_type}/{id}/summarize" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/environment" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/environment/{id}" = {
        for method in ["delete", "get", "options", "patch"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/environment-object/{object_type}/{object_id}" = {
        for method in ["get", "options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/environment-object/{object_type}/{object_id}/{environment_slug}" = {
        for method in ["delete", "get", "options", "put"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_type"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "environment_slug"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/version" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/version-0.0.54" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/xact-id" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/test-automation" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/service-token/upsert" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/service-token/{name}" = {
        for method in ["options", "head", "get"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "name"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/version" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/status" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/apiserver/status" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/status" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/status/active" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/backfill/status/failed" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/vacuum/status" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/vacuum/reset_state" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/vacuum/object/{object_id}" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/vacuum/index/object/{object_id}" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/vacuum/segment_wal/object/{object_id}" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/automation/flush-cache" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/automation/cloud-identity" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/automation/cron" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/automation/cron/{id}/status" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/automation/cron/{id}/run" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/automation/cron/{id}/reset" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/automation/cron/{id}/reschedule" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/automation/cron/{id}/migrate" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/automation/cron/migrate" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/automation/loop/retry" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/automation/scoring" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/automation/scoring/{automation_id}" = {
        for method in ["options", "patch"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "automation_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/billing/status" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/billing/refresh" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/plan-capabilities/refresh" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/billing/telemetry/ingest" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/time_based_retention/status" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/time_based_retention/reset_state" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/time_based_retention/object/{object_id}" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "object_id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/time_based_retention" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/pools" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/pools/{action}" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "action"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/brainstore/routes" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/brainstore/routes/{action}" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "action"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/.well-known/{resource}" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "resource"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/.well-known/{resource}/{subresource}" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "resource"
              in       = "path"
              required = true
              type     = "string"
            },
            {
              name     = "subresource"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/oauth/{command}" = {
        for method in ["get", "options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "command"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/mcp" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/register" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/authorize" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/token" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/sse" = {
        for method in ["get", "options"] : method => local.snippet_api_json_text_method
      }
      "/deep-search" = {
        for method in ["get", "options", "post"] : method => local.snippet_api_json_text_method
      }
      "/deep-search/{id}" = {
        for method in ["get", "options", "patch", "delete"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/mcp-client/well-known" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/mcp-client/token" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/mcp-client/proxy" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/mcp-client/oauth-register" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/mcp-client/project" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/integrations/{integration}/execute" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "integration"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/integrations/{integration}/deliver" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "integration"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/integrations/{integration}/status" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "integration"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/simulations" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/simulations/{id}" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/simulations/{id}/events" = {
        for method in ["get", "options"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/simulations/{id}/cancel" = {
        for method in ["options", "post"] : method => merge(local.snippet_api_json_text_method, {
          parameters = [
            {
              name     = "id"
              in       = "path"
              required = true
              type     = "string"
            }
          ]
        })
      }
      "/topic-map-btmap-url" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
      "/protected-field-policy/refresh" = {
        for method in ["options", "post"] : method => local.snippet_api_json_text_method
      }
    }

    x-amazon-apigateway-binary-media-types = [
      "*/*",
      "application/json",
      "application/octet-stream",
      "application/x-tar",
      "application/zip",
      "audio/basic",
      "audio/ogg",
      "audio/mp4",
      "audio/mpeg",
      "audio/wav",
      "audio/webm",
      "image/png",
      "image/jpg",
      "image/jpeg",
      "image/gif",
      "video/ogg",
      "video/mpeg",
      "video/webm"
    ]
  }
}
