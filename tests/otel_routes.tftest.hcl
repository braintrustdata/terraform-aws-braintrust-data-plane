mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name           = "bt-test"
  api_ecs_alb_arn           = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/api/1111111111111111"
  api_ecs_alb_domain        = "internal-api.us-east-1.elb.amazonaws.com"
  api_ecs_alb_https_enabled = false
  api_handler_function_arn  = "arn:aws:lambda:us-east-1:123456789012:function:api"
  ai_proxy_function_url     = "https://proxy.lambda-url.us-east-1.on.aws/"
  enable_ecs_api            = false
}

run "otel_routes_reach_the_api_handler" {
  command = plan
  module { source = "./modules/ingress" }

  assert {
    condition = alltrue([
      for path, media_types in {
        "/otel/v1/logs"    = ["application/json", "application/x-protobuf"]
        "/otel/v1/traces"  = ["application/json", "application/x-protobuf"]
        "/otel/v1/metrics" = ["application/x-protobuf"]
        } : try(
        toset(keys(jsondecode(aws_api_gateway_rest_api.api[0].body).paths[path])) == toset(["options", "post"])
        && alltrue([
          for method in values(jsondecode(aws_api_gateway_rest_api.api[0].body).paths[path]) :
          toset(method.consumes) == toset(media_types)
          && method["x-amazon-apigateway-integration"].type == "aws_proxy"
          && method["x-amazon-apigateway-integration"].uri == "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/${var.api_handler_function_arn}/invocations"
        ]),
        false,
      )
    ])
    error_message = "OTLP logs, traces, and metrics must expose OPTIONS and POST through the API handler Lambda proxy. All three must accept protobuf, and only logs and traces may accept JSON."
  }
}
