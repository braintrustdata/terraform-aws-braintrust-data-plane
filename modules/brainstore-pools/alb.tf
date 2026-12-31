locals {
  # "01".."NN", like the US PoolALB suffixes. Raising alb_count adds ALBs.
  # Each ALB holds up to 100 target groups, about 99 pools.
  pool_alb_suffixes = toset([for i in range(1, var.alb_count + 1) : format("%02d", i)])
}

resource "aws_security_group" "pools_alb" {
  name        = "${var.deployment_name}-brainstore-pools-alb"
  description = "Security group for the Brainstore pools ALB"
  vpc_id      = var.vpc_id
  tags = merge({
    Name = "${var.deployment_name}-brainstore-pools-alb"
  }, local.common_tags)
}

resource "aws_vpc_security_group_ingress_rule" "pools_alb_ingress_from_authorized_security_groups" {
  for_each = var.authorized_security_groups

  security_group_id            = aws_security_group.pools_alb.id
  referenced_security_group_id = each.value
  from_port                    = local.container_port
  to_port                      = local.container_port
  ip_protocol                  = "tcp"
  description                  = "Allow HTTP traffic from ${each.key}."
  tags                         = local.common_tags
}

resource "aws_vpc_security_group_egress_rule" "pools_alb_egress_to_pool_hosts" {
  security_group_id            = aws_security_group.pools_alb.id
  referenced_security_group_id = aws_security_group.pool_host.id
  from_port                    = local.container_port
  to_port                      = local.container_port
  ip_protocol                  = "tcp"
  description                  = "Allow traffic to Brainstore pool hosts."
  tags                         = local.common_tags
}

resource "aws_lb" "pools" {
  for_each = local.pool_alb_suffixes

  name               = "${var.deployment_name}-pools-${each.key}"
  internal           = true
  load_balancer_type = "application"
  subnets            = var.private_subnet_ids
  security_groups    = [aws_security_group.pools_alb.id]

  idle_timeout      = var.alb_idle_timeout
  client_keep_alive = var.alb_client_keep_alive

  tags = merge({
    Name           = "${var.deployment_name}-pools-${each.key}"
    BrainstoreRole = "ReaderPool"
  }, local.common_tags)
}

# api-ts adds one listener rule and target group per pool. A query for a pool
# with no rule gets this 503, and the API retries it on the shared readers.
resource "aws_lb_listener" "pools" {
  for_each = local.pool_alb_suffixes

  load_balancer_arn = aws_lb.pools[each.key].arn
  port              = local.container_port
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "no-pool-route"
      status_code  = "503"
    }
  }

  tags = merge({
    Name = "${var.deployment_name}-pools-${each.key}"
  }, local.common_tags)
}
