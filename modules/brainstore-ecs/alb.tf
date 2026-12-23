resource "aws_lb" "brainstore" {
  name               = local.lb_name
  internal           = true
  load_balancer_type = "application"
  subnets            = var.private_subnet_ids
  security_groups    = [aws_security_group.alb.id]

  idle_timeout      = var.alb_idle_timeout
  client_keep_alive = var.alb_client_keep_alive

  tags = merge({
    Name           = local.lb_name
    BrainstoreRole = local.brainstore_role_tag
  }, local.common_tags)
}

resource "aws_lb_target_group" "brainstore" {
  # awsvpc tasks register by IP. The target type can't change in place, so the
  # ip target group has its own name, and the old one is replaced after the new
  # one is attached.
  name                          = local.target_group_name
  port                          = local.container_port
  protocol                      = "HTTP"
  protocol_version              = "HTTP1"
  target_type                   = local.awsvpc ? "ip" : "instance"
  vpc_id                        = var.vpc_id
  load_balancing_algorithm_type = "least_outstanding_requests"
  deregistration_delay          = var.deregistration_delay

  # Same check as the CloudFormation ECS readers.
  health_check {
    path                = "/"
    matcher             = "200-399"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  lifecycle {
    create_before_destroy = true
  }

  tags = merge({
    Name = local.target_group_name
  }, local.common_tags)
}

resource "aws_lb_listener" "brainstore" {
  load_balancer_arn = aws_lb.brainstore.arn
  port              = local.container_port
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.brainstore.arn
  }

  tags = merge({
    Name = local.lb_name
  }, local.common_tags)
}
