locals {
  cloudfront_PrivateGatewayOrigin = "PrivateGatewayOrigin"
}

resource "aws_cloudfront_vpc_origin" "gateway" {
  # Keeps the v7 address (gateway[0]), so a rollback to v7 doesn't replace the attached VPC origin.
  count = 1

  vpc_origin_endpoint_config {
    name                   = "${var.deployment_name}-gateway"
    arn                    = var.gateway_alb_arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = "http-only"

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }

  tags = merge({
    CloudFrontVpcOriginIngressRuleId = var.gateway_cloudfront_ingress_rule_id
  }, local.common_tags)
}
