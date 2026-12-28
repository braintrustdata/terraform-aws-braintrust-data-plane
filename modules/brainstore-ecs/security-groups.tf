resource "aws_security_group" "alb" {
  name        = "${local.name}-alb"
  description = "Security group for the Brainstore ${var.fleet_name} ALB"
  vpc_id      = var.vpc_id
  tags = merge({
    Name = "${local.name}-alb"
  }, local.common_tags)
}

resource "aws_vpc_security_group_ingress_rule" "alb_ingress_from_authorized_security_groups" {
  for_each = var.authorized_security_groups

  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = each.value
  from_port                    = local.container_port
  to_port                      = local.container_port
  ip_protocol                  = "tcp"
  description                  = "Allow HTTP traffic from ${each.key}."
  tags                         = local.common_tags
}

# The ALB reaches the containers through the host security group, or through the
# task security group when the tasks use awsvpc networking.
resource "aws_vpc_security_group_egress_rule" "alb_egress_to_hosts" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = local.alb_target_security_group_id
  from_port                    = local.container_port
  to_port                      = local.container_port
  ip_protocol                  = "tcp"
  description                  = "Allow traffic to the Brainstore ${var.fleet_name} ${local.awsvpc ? "tasks" : "hosts"}."
  tags                         = local.common_tags
}

# Hosts also join the shared Brainstore instance security group, which the
# database, Redis, and API already accept, and which allows all egress. This
# group only adds the ALB path to the containers.
resource "aws_security_group" "host" {
  name        = "${local.name}-host"
  description = "Security group for the Brainstore ${var.fleet_name} hosts"
  vpc_id      = var.vpc_id
  tags = merge({
    Name = "${local.name}-host"
  }, local.common_tags)
}

# With awsvpc, each task ENI gets its own security group. It joins the shared
# Brainstore instance security group too, and this group only adds the ALB path.
resource "aws_security_group" "task" {
  count = local.awsvpc ? 1 : 0

  name        = "${local.name}-task"
  description = "Security group for the Brainstore ${var.fleet_name} task ENIs"
  vpc_id      = var.vpc_id
  tags = merge({
    Name = "${local.name}-task"
  }, local.common_tags)

  # Delete only after the service stops using it (awsvpc -> host).
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "host_ingress_from_alb" {
  security_group_id            = local.alb_target_security_group_id
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = local.container_port
  to_port                      = local.container_port
  ip_protocol                  = "tcp"
  description                  = "Allow traffic and health checks from the Brainstore ${var.fleet_name} ALB."
  tags                         = local.common_tags
}
