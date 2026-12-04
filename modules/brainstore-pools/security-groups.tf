# Pool hosts also join the shared Brainstore instance security group, which the
# database, Redis, and API already accept. This group only adds the pools ALB
# path to the containers.
resource "aws_security_group" "pool_host" {
  name        = "${var.deployment_name}-brainstore-pool-host"
  description = "Security group for Brainstore pool hosts"
  vpc_id      = var.vpc_id
  tags = merge({
    Name = "${var.deployment_name}-brainstore-pool-host"
  }, local.common_tags)
}

resource "aws_vpc_security_group_ingress_rule" "pool_host_ingress_from_pools_alb" {
  security_group_id            = aws_security_group.pool_host.id
  referenced_security_group_id = aws_security_group.pools_alb.id
  from_port                    = local.container_port
  to_port                      = local.container_port
  ip_protocol                  = "tcp"
  description                  = "Allow traffic and health checks from the Brainstore pools ALB."
  tags                         = local.common_tags
}

resource "aws_vpc_security_group_egress_rule" "pool_host_egress_all" {
  security_group_id = aws_security_group.pool_host.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
  description       = "Allow all outbound traffic from Brainstore pool hosts."
  tags              = local.common_tags
}
