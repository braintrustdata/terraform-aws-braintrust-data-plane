locals {
  api_task_subnets = var.api_task_secondary_cidr == null ? {} : {
    for index, az in [var.private_subnet_1_az, var.private_subnet_2_az, var.private_subnet_3_az] :
    tostring(index + 1) => {
      cidr_block        = cidrsubnet(var.api_task_secondary_cidr, 2, index)
      availability_zone = az
    }
  }
}

resource "aws_vpc_ipv4_cidr_block_association" "api_task" {
  count      = var.api_task_secondary_cidr != null ? 1 : 0
  vpc_id     = aws_vpc.vpc.id
  cidr_block = var.api_task_secondary_cidr

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_subnet" "api_task" {
  for_each                = local.api_task_subnets
  vpc_id                  = aws_vpc_ipv4_cidr_block_association.api_task[0].vpc_id
  cidr_block              = each.value.cidr_block
  availability_zone       = each.value.availability_zone
  map_public_ip_on_launch = false

  tags = merge({
    Name = "${var.deployment_name}-ecs-api-private-${each.key}"
  }, local.common_tags)

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route_table_association" "api_task" {
  for_each       = aws_subnet.api_task
  subnet_id      = each.value.id
  route_table_id = aws_route_table.private_route_table.id

  lifecycle {
    create_before_destroy = true
  }
}
