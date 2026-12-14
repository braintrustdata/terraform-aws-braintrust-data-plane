locals {
  backends = {
    api     = { service = local.api_name, port = local.api_port, node_port = 30800, health_path = "/" }
    gateway = { service = local.gateway_name, port = local.gateway_port, node_port = 30808, health_path = "/health" }
  }

  loop_backends = {
    api        = { service = local.api_name, port = local.api_port }
    gateway    = { service = local.gateway_name, port = local.gateway_port }
    brainstore = { service = "brainstore-fastreader", port = 4000 }
  }
  node_port_services = merge(
    { for name, backend in local.backends : name => merge(backend, { suffix = "ingress" }) },
    var.infrastructure.loop_runtime == null ? {} : {
      for name, backend in local.loop_backends : "loop_${name}" => merge(backend, {
        node_port = var.infrastructure.loop_runtime.node_ports[name]
        suffix    = "loop"
      })
    }
  )
}

resource "aws_security_group" "ingress" {
  name        = "${var.infrastructure.deployment_name}-eks-api-alb"
  description = "HTTPS ingress for the EKS data plane"
  vpc_id      = var.infrastructure.vpc_id
  tags        = var.infrastructure.tags
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  for_each          = var.ingress.source_cidrs
  security_group_id = aws_security_group.ingress.id
  cidr_ipv4         = each.key
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  tags              = var.infrastructure.tags
}

resource "aws_vpc_security_group_egress_rule" "nodes" {
  for_each                     = local.backends
  security_group_id            = aws_security_group.ingress.id
  referenced_security_group_id = var.infrastructure.node_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = each.value.node_port
  to_port                      = each.value.node_port
  tags                         = var.infrastructure.tags
}

resource "aws_vpc_security_group_ingress_rule" "nodes" {
  for_each                     = local.backends
  security_group_id            = var.infrastructure.node_security_group_id
  referenced_security_group_id = aws_security_group.ingress.id
  ip_protocol                  = "tcp"
  from_port                    = each.value.node_port
  to_port                      = each.value.node_port
  tags                         = var.infrastructure.tags
}

resource "aws_lb" "api" {
  name               = "${var.infrastructure.deployment_name}-eks-api"
  internal           = var.ingress.internal
  load_balancer_type = "application"
  subnets            = coalesce(var.ingress.subnet_ids, var.infrastructure.private_subnet_ids)
  security_groups    = [aws_security_group.ingress.id]
  idle_timeout       = 300
  tags               = var.infrastructure.tags
}

resource "aws_lb_target_group" "backend" {
  for_each    = local.backends
  name_prefix = "${substr(each.key, 0, 4)}-"
  vpc_id      = var.infrastructure.vpc_id
  target_type = "instance"
  protocol    = "HTTP"
  port        = each.value.node_port
  tags        = var.infrastructure.tags

  health_check {
    path    = each.value.health_path
    matcher = "200"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_autoscaling_attachment" "services" {
  for_each               = local.backends
  autoscaling_group_name = var.infrastructure.services_autoscaling_group
  lb_target_group_arn    = aws_lb_target_group.backend[each.key].arn
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.api.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = var.ingress.certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  tags              = var.infrastructure.tags

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.backend["api"].arn
  }
}

resource "aws_lb_listener_rule" "gateway" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 100
  tags         = var.infrastructure.tags

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.backend["gateway"].arn
  }

  condition {
    path_pattern {
      values = ["/v1/proxy", "/v1/proxy/*"]
    }
  }
}

resource "aws_route53_record" "api" {
  zone_id = var.ingress.route53_zone_id
  name    = var.ingress.domain_name
  type    = "A"

  alias {
    name                   = aws_lb.api.dns_name
    zone_id                = aws_lb.api.zone_id
    evaluate_target_health = true
  }
}

resource "kubernetes_service_v1" "ingress" {
  for_each = local.node_port_services

  metadata {
    name      = "${each.value.service}-${each.value.suffix}"
    namespace = kubernetes_namespace_v1.braintrust.metadata[0].name
  }
  spec {
    type                    = "NodePort"
    external_traffic_policy = "Cluster"
    selector                = { app = each.value.service }
    port {
      name        = "http"
      port        = each.value.port
      target_port = each.value.port
      node_port   = each.value.node_port
    }
  }
}
