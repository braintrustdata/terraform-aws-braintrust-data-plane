mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name           = "bt-test"
  api_ecs_alb_arn           = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/api/1111111111111111"
  api_ecs_alb_domain        = "internal-api.us-east-1.elb.amazonaws.com"
  api_ecs_alb_https_enabled = false
  gateway_alb_arn           = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/gateway/1111111111111111"
  gateway_alb_dns_name      = "gateway.internal"
}

# Voice paths have no CloudFront behavior of their own. The default behavior
# already sends them uncached to the API ECS ALB, whose listener rules route
# them to the background pool.
run "voice_uses_default_behavior" {
  command = plan
  module { source = "./modules/ingress" }
  assert {
    condition = !anytrue([
      for behavior in aws_cloudfront_distribution.dataplane.ordered_cache_behavior :
      contains(["/v1/project/*/simulated_user/*/session", "/v1/voice_session/*/connect"], behavior.path_pattern)
    ])
    error_message = "Voice paths must not get CloudFront behaviors that duplicate the default behavior."
  }
  assert {
    condition = (
      aws_cloudfront_distribution.dataplane.default_cache_behavior[0].target_origin_id == "ApiEcsOrigin"
      && aws_cloudfront_distribution.dataplane.default_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
      && contains(aws_cloudfront_distribution.dataplane.default_cache_behavior[0].allowed_methods, "POST")
      && contains(aws_cloudfront_distribution.dataplane.default_cache_behavior[0].allowed_methods, "GET")
      && contains(aws_cloudfront_distribution.dataplane.default_cache_behavior[0].allowed_methods, "OPTIONS")
    )
    error_message = "The default behavior must send voice requests uncached to API ECS."
  }
  assert {
    condition     = aws_cloudfront_origin_request_policy.all_viewer_with_forwarded_proto.headers_config[0].header_behavior == "allViewerAndWhitelistCloudFront"
    error_message = "The HTTP API origin must forward authorization and WebSocket upgrade headers."
  }
}

run "voice_with_ecs_https_origin" {
  command = plan
  module { source = "./modules/ingress" }
  variables {
    api_ecs_alb_https_enabled = true
    api_ecs_alb_domain        = "origin.example.com"
  }
  assert {
    condition = (
      aws_cloudfront_distribution.dataplane.default_cache_behavior[0].target_origin_id == "ApiEcsOrigin"
      && aws_cloudfront_distribution.dataplane.default_cache_behavior[0].origin_request_policy_id == "b689b0a8-53d0-40ab-baf2-68738e2966ac"
    )
    error_message = "HTTPS ALB voice requests must avoid forwarding the viewer Host header."
  }
}
