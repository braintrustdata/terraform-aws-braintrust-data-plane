locals {
  tags = merge(var.custom_tags, { BraintrustDeploymentName = var.deployment_name })
  backends = {
    api        = { listener_port = 80, node_port = 30900, health_path = "/" }
    gateway    = { listener_port = 8080, node_port = 30908, health_path = "/health" }
    brainstore = { listener_port = 4000, node_port = 30400, health_path = "/" }
  }
  base_url = "http://${aws_lb.callbacks.dns_name}"
}

resource "aws_security_group" "callbacks" {
  name        = "${var.deployment_name}-eks-loop-back"
  description = "Private access from Loop Runtime to the EKS data plane"
  vpc_id      = var.vpc_id
  tags        = local.tags
}

resource "aws_vpc_security_group_ingress_rule" "loop_runtime" {
  for_each                     = local.backends
  security_group_id            = aws_security_group.callbacks.id
  referenced_security_group_id = var.loop_runtime_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = each.value.listener_port
  to_port                      = each.value.listener_port
  tags                         = local.tags
}

resource "aws_vpc_security_group_egress_rule" "nodes" {
  for_each                     = local.backends
  security_group_id            = aws_security_group.callbacks.id
  referenced_security_group_id = var.node_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = each.value.node_port
  to_port                      = each.value.node_port
  tags                         = local.tags
}

resource "aws_vpc_security_group_ingress_rule" "nodes" {
  for_each                     = local.backends
  security_group_id            = var.node_security_group_id
  referenced_security_group_id = aws_security_group.callbacks.id
  ip_protocol                  = "tcp"
  from_port                    = each.value.node_port
  to_port                      = each.value.node_port
  tags                         = local.tags
}

resource "aws_lb" "callbacks" {
  name                             = "${var.deployment_name}-eks-loop-back"
  internal                         = true
  load_balancer_type               = "network"
  enable_cross_zone_load_balancing = true
  subnets                          = var.private_subnet_ids
  security_groups                  = [aws_security_group.callbacks.id]
  tags                             = local.tags
}

resource "aws_lb_target_group" "backend" {
  for_each           = local.backends
  name_prefix        = "ekl-"
  port               = each.value.node_port
  protocol           = "TCP"
  target_type        = "instance"
  preserve_client_ip = false
  vpc_id             = var.vpc_id
  tags               = local.tags

  health_check {
    protocol = "HTTP"
    path     = each.value.health_path
    matcher  = "200"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_listener" "backend" {
  for_each          = local.backends
  load_balancer_arn = aws_lb.callbacks.arn
  port              = each.value.listener_port
  protocol          = "TCP"
  tags              = local.tags

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.backend[each.key].arn
  }
}

resource "aws_autoscaling_attachment" "backend" {
  for_each               = local.backends
  autoscaling_group_name = var.services_autoscaling_group
  lb_target_group_arn    = aws_lb_target_group.backend[each.key].arn
}
