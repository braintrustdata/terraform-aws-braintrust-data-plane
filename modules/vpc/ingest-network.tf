locals {
  ingest_subnets = merge([
    for cidr in var.ingest_secondary_cidrs : {
      for index, az in [var.private_subnet_1_az, var.private_subnet_2_az, var.private_subnet_3_az] :
      "${cidr}-${index + 1}" => {
        group_cidr = cidr
        cidr_block = cidrsubnet(cidr, 2, index)
        az         = az
        number     = index + 1
      }
    }
  ]...)
}

resource "aws_vpc_ipv4_cidr_block_association" "ingest" {
  for_each   = var.ingest_secondary_cidrs
  vpc_id     = aws_vpc.vpc.id
  cidr_block = each.key
}

resource "aws_subnet" "ingest" {
  for_each          = local.ingest_subnets
  vpc_id            = aws_vpc_ipv4_cidr_block_association.ingest[each.value.group_cidr].vpc_id
  cidr_block        = each.value.cidr_block
  availability_zone = each.value.az

  tags = merge({
    Name = "${var.deployment_name}-${var.vpc_name}-ingest-${replace(each.value.group_cidr, "/", "-")}-${each.value.number}"
  }, local.common_tags)
}

resource "aws_route_table_association" "ingest" {
  for_each       = aws_subnet.ingest
  subnet_id      = each.value.id
  route_table_id = aws_route_table.private_route_table.id
}
