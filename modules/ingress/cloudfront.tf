locals {
  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html#managed-cache-policy-caching-disabled
  cloudfront_CachingDisabled = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html
  cloudfront_AllViewerExceptHostHeader = "b689b0a8-53d0-40ab-baf2-68738e2966ac"
  cloudfront_AIProxyOrigin             = "AIProxyOrigin"
  cloudfront_ApiEcsOrigin              = "ApiEcsOrigin"
  cloudfront_CloudflareProxy           = "CloudflareProxy"
  cloudfront_GatewayOrigin             = "GatewayOrigin"
  cloudfront_APIGatewayOrigin          = "APIGatewayOrigin"
  cloudfront_LoopRuntimeOrigin         = "LoopRuntimeOrigin"
  cloudfront_ProxyOrigin               = var.use_global_ai_proxy ? local.cloudfront_CloudflareProxy : local.cloudfront_AIProxyOrigin

  cloudfront_api_origin_id = var.enable_ecs_api ? local.cloudfront_ApiEcsOrigin : local.cloudfront_APIGatewayOrigin

  # /v1/proxy origin priority: hosted global → private gateway VPC origin →
  # ECS API ALB (when enable_ecs_api) → AI Proxy Lambda / Cloudflare.
  cloudfront_proxy_origin_id = (
    var.use_global_ai_gateway_origin ? local.cloudfront_GatewayOrigin : (
      local.enable_private_gateway_cloudfront_origin ? local.cloudfront_PrivateGatewayOrigin : (
        var.enable_ecs_api ? local.cloudfront_ApiEcsOrigin : local.cloudfront_ProxyOrigin
      )
    )
  )

  cloudfront_function_origin_id = var.enable_ecs_api ? local.cloudfront_ApiEcsOrigin : local.cloudfront_ProxyOrigin

  # When CloudFront reaches the ECS ALB over HTTP, the ALB sets X-Forwarded-Proto=http even
  # though the viewer connected to CloudFront over HTTPS. Add CloudFront-Forwarded-Proto so
  # the API can recover the viewer protocol. Do not use this policy for HTTPS origins because
  # forwarding the viewer Host header can make CloudFront validate the ALB certificate against
  # the viewer hostname; the ALB already sets X-Forwarded-Proto=https in that case.
  # The policy resource is always created; this flag only controls whether it is attached.
  cloudfront_use_ecs_forwarded_proto_policy = (var.enable_ecs_api || var.enable_voice_sessions) && !var.api_ecs_alb_https_enabled
  cloudfront_ecs_origin_request_policy_id = (
    local.cloudfront_use_ecs_forwarded_proto_policy
    ? aws_cloudfront_origin_request_policy.all_viewer_with_forwarded_proto.id
    : local.cloudfront_AllViewerExceptHostHeader
  )
  cloudfront_origin_request_policy_for_origin = {
    (local.cloudfront_ApiEcsOrigin)         = local.cloudfront_ecs_origin_request_policy_id
    (local.cloudfront_APIGatewayOrigin)     = local.cloudfront_AllViewerExceptHostHeader
    (local.cloudfront_AIProxyOrigin)        = local.cloudfront_AllViewerExceptHostHeader
    (local.cloudfront_CloudflareProxy)      = local.cloudfront_AllViewerExceptHostHeader
    (local.cloudfront_GatewayOrigin)        = local.cloudfront_AllViewerExceptHostHeader
    (local.cloudfront_PrivateGatewayOrigin) = local.cloudfront_AllViewerExceptHostHeader
    (local.cloudfront_LoopRuntimeOrigin)    = local.cloudfront_AllViewerExceptHostHeader
  }
}

# Forwards all viewer headers/cookies/query strings plus CloudFront-Forwarded-Proto. This is
# safe only for the HTTP ECS origin; HTTPS origins must not forward the viewer Host header.
#
# Always created (not gated on enable_ecs_api or ALB HTTPS). CloudFront rejects deleting an
# origin request policy while a distribution still references it, and distribution updates
# deploy asynchronously. Gating this resource caused enable_ecs_api rollback (true → false)
# to fail: Terraform detached the policy and deleted it in the same apply, before CloudFront
# finished deploying. Keep the policy and only attach it when routing to the HTTP ECS origin.
resource "aws_cloudfront_origin_request_policy" "all_viewer_with_forwarded_proto" {
  name    = "${var.deployment_name}-all-viewer-with-forwarded-proto"
  comment = "All viewer headers plus CloudFront-Forwarded-Proto (for HTTP ECS ALB origin)"

  cookies_config {
    cookie_behavior = "all"
  }

  headers_config {
    header_behavior = "allViewerAndWhitelistCloudFront"
    headers {
      items = ["CloudFront-Forwarded-Proto"]
    }
  }

  query_strings_config {
    query_string_behavior = "all"
  }
}

resource "aws_cloudfront_vpc_origin" "api_ecs" {
  vpc_origin_endpoint_config {
    name                   = "${var.deployment_name}-api-ecs"
    arn                    = var.api_ecs_alb_arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = var.api_ecs_alb_https_enabled ? "https-only" : "http-only"

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }

  timeouts {
    create = "30m"
    update = "30m"
  }

  tags = local.common_tags
}

resource "aws_cloudfront_distribution" "dataplane" {
  comment      = "Braintrust Dataplane - ${var.deployment_name}"
  enabled      = true
  http_version = "http2and3"
  web_acl_id   = var.waf_acl_id
  price_class  = var.cloudfront_price_class
  aliases      = var.custom_domain != null ? [var.custom_domain] : null

  dynamic "origin" {
    for_each = var.enable_ecs_api ? [] : [1]
    content {
      origin_id           = local.cloudfront_APIGatewayOrigin
      origin_path         = "/api"
      domain_name         = "${aws_api_gateway_rest_api.api[0].id}.execute-api.${data.aws_region.current.region}.amazonaws.com"
      connection_attempts = var.cloudfront_origin_connection_attempts

      custom_origin_config {
        origin_protocol_policy   = "https-only"
        origin_read_timeout      = var.cloudfront_origin_read_timeout
        origin_keepalive_timeout = 60
        https_port               = 443
        http_port                = 80
        origin_ssl_protocols     = ["TLSv1.2"]
      }

      # This is required so that the MCP server can redirect to the correct domain
      dynamic "custom_header" {
        for_each = var.custom_domain != null ? [1] : []
        content {
          name  = "X-CloudFront-Domain"
          value = var.custom_domain
        }
      }
    }
  }

  dynamic "origin" {
    for_each = var.enable_ecs_api ? [] : [1]
    content {
      domain_name         = trimsuffix(trimprefix(var.ai_proxy_function_url, "https://"), "/")
      origin_id           = local.cloudfront_AIProxyOrigin
      connection_attempts = var.cloudfront_origin_connection_attempts

      custom_origin_config {
        origin_protocol_policy   = "https-only"
        origin_read_timeout      = var.cloudfront_origin_read_timeout
        origin_keepalive_timeout = 60
        https_port               = 443
        http_port                = 80
        origin_ssl_protocols     = ["TLSv1.2"]
      }
    }
  }

  origin {
    domain_name         = "braintrustproxy.com"
    origin_id           = local.cloudfront_CloudflareProxy
    connection_attempts = var.cloudfront_origin_connection_attempts

    custom_origin_config {
      origin_protocol_policy   = "https-only"
      origin_read_timeout      = var.cloudfront_origin_read_timeout
      origin_keepalive_timeout = 60
      https_port               = 443
      http_port                = 80
      origin_ssl_protocols     = ["TLSv1.2"]
    }
  }

  origin {
    domain_name         = trimsuffix(replace(var.global_ai_gateway_origin_domain, "/^https?:\\/\\//", ""), "/")
    origin_id           = local.cloudfront_GatewayOrigin
    connection_attempts = var.cloudfront_origin_connection_attempts

    custom_origin_config {
      origin_protocol_policy   = "https-only"
      origin_read_timeout      = var.cloudfront_origin_read_timeout
      origin_keepalive_timeout = 60
      https_port               = 443
      http_port                = 80
      origin_ssl_protocols     = ["TLSv1.2"]
    }
  }

  origin {
    origin_id           = local.cloudfront_ApiEcsOrigin
    domain_name         = var.api_ecs_alb_domain
    connection_attempts = var.cloudfront_origin_connection_attempts

    vpc_origin_config {
      vpc_origin_id            = aws_cloudfront_vpc_origin.api_ecs.id
      origin_keepalive_timeout = 60
      origin_read_timeout      = var.cloudfront_origin_read_timeout
    }

    dynamic "custom_header" {
      for_each = var.custom_domain != null ? [1] : []
      content {
        name  = "X-CloudFront-Domain"
        value = var.custom_domain
      }
    }
  }

  dynamic "origin" {
    for_each = local.enable_private_gateway_cloudfront_origin ? [1] : []
    content {
      domain_name         = var.gateway_alb_dns_name
      origin_id           = local.cloudfront_PrivateGatewayOrigin
      connection_attempts = var.cloudfront_origin_connection_attempts

      vpc_origin_config {
        vpc_origin_id            = aws_cloudfront_vpc_origin.gateway[0].id
        origin_read_timeout      = var.cloudfront_origin_read_timeout
        origin_keepalive_timeout = 60
      }
    }
  }

  dynamic "origin" {
    for_each = var.enable_loop_runtime ? [1] : []
    content {
      domain_name         = var.loop_runtime_alb_dns_name
      origin_id           = local.cloudfront_LoopRuntimeOrigin
      connection_attempts = var.cloudfront_origin_connection_attempts

      vpc_origin_config {
        vpc_origin_id            = aws_cloudfront_vpc_origin.loop_runtime[0].id
        origin_read_timeout      = var.cloudfront_origin_read_timeout
        origin_keepalive_timeout = 60
      }
    }
  }

  default_cache_behavior {
    allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods         = ["GET", "HEAD", "OPTIONS"]
    target_origin_id       = local.cloudfront_api_origin_id
    viewer_protocol_policy = "redirect-to-https"

    cache_policy_id          = local.cloudfront_CachingDisabled
    origin_request_policy_id = local.cloudfront_origin_request_policy_for_origin[local.cloudfront_api_origin_id]
  }

  dynamic "ordered_cache_behavior" {
    for_each = var.enable_voice_sessions ? toset([
      "/v1/project/*/simulated_user/*/session",
      "/v1/voice_session/*/connect",
    ]) : toset([])
    content {
      path_pattern           = ordered_cache_behavior.value
      allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods         = ["GET", "HEAD", "OPTIONS"]
      target_origin_id       = local.cloudfront_ApiEcsOrigin
      viewer_protocol_policy = "redirect-to-https"

      cache_policy_id          = local.cloudfront_CachingDisabled
      origin_request_policy_id = local.cloudfront_ecs_origin_request_policy_id
    }
  }

  dynamic "ordered_cache_behavior" {
    for_each = toset(["/v1/proxy", "/v1/proxy/*"])
    content {
      path_pattern           = ordered_cache_behavior.value
      allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods         = ["GET", "HEAD", "OPTIONS"]
      target_origin_id       = local.cloudfront_proxy_origin_id
      viewer_protocol_policy = "redirect-to-https"

      cache_policy_id          = local.cloudfront_CachingDisabled
      origin_request_policy_id = local.cloudfront_origin_request_policy_for_origin[local.cloudfront_proxy_origin_id]
    }
  }

  dynamic "ordered_cache_behavior" {
    for_each = toset([
      "/v1/eval", "/v1/eval/*",
      "/v1/function/*/?*",
      "/function/*"
    ])
    content {
      path_pattern           = ordered_cache_behavior.value
      allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods         = ["GET", "HEAD", "OPTIONS"]
      target_origin_id       = local.cloudfront_function_origin_id
      viewer_protocol_policy = "redirect-to-https"

      cache_policy_id          = local.cloudfront_CachingDisabled
      origin_request_policy_id = local.cloudfront_origin_request_policy_for_origin[local.cloudfront_function_origin_id]
    }
  }

  dynamic "ordered_cache_behavior" {
    for_each = var.enable_loop_runtime ? toset(["/loop/runtime", "/loop/runtime/*"]) : toset([])
    content {
      path_pattern           = ordered_cache_behavior.value
      allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods         = ["GET", "HEAD", "OPTIONS"]
      target_origin_id       = local.cloudfront_LoopRuntimeOrigin
      viewer_protocol_policy = "redirect-to-https"

      cache_policy_id          = local.cloudfront_CachingDisabled
      origin_request_policy_id = local.cloudfront_origin_request_policy_for_origin[local.cloudfront_LoopRuntimeOrigin]
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = var.custom_certificate_arn != null ? false : true
    acm_certificate_arn            = var.custom_certificate_arn

    # These can only be set if cloudfront_default_certificate is false
    minimum_protocol_version = var.custom_certificate_arn != null ? coalesce(var.cloudfront_minimum_protocol_version, "TLSv1.3_2025") : null
    ssl_support_method       = var.custom_certificate_arn != null ? "sni-only" : null
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  tags = local.common_tags

  # The origin block does not reference these, so without this edge Terraform
  # destroys them while CloudFront still routes to API Gateway.
  depends_on = [
    aws_api_gateway_stage.api,
    aws_lambda_permission.api_gateway,
  ]
}
