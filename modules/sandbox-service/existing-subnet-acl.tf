# Managed VPCs retain their existing resource addresses in modules/vpc.
data "aws_vpc" "sandbox" {
  count = var.manage_existing_subnet_network_acl ? 1 : 0
  id    = var.vpc_id
}

# Check all three subnets together so one conflict blocks every association.
data "aws_network_acls" "custom" {
  count  = var.manage_existing_subnet_network_acl ? 1 : 0
  vpc_id = var.vpc_id
  filter {
    name   = "association.subnet-id"
    values = var.private_subnet_ids
  }
  filter {
    name   = "default"
    values = ["false"]
  }
}

# The new ACL ID is unknown on the first plan. A deployment-specific tag
# permits an early conflict check. Only the exact resource ID authorizes reuse.
data "aws_network_acls" "sandbox" {
  count  = var.manage_existing_subnet_network_acl ? 1 : 0
  vpc_id = var.vpc_id
  tags   = { BraintrustSandboxACL = var.deployment_name }
}

locals {
  unrecognized_acl_ids = var.manage_existing_subnet_network_acl ? setsubtract(
    data.aws_network_acls.custom[0].ids, data.aws_network_acls.sandbox[0].ids
  ) : toset([])

  acl_resolution = <<-EOT
    To keep your existing ACLs, set sandbox_service_manage_existing_subnet_network_acl = false in the data plane module call and run terraform plan again.

    To transfer management to the data plane module, review the VPC default ACL first. In the configuration that owns the conflicting associations, release only those associations to the VPC default ACL. Keep the subnets and routes intact. Then run a fresh data plane plan.
  EOT
}

resource "aws_network_acl" "sandbox" {
  count  = var.manage_existing_subnet_network_acl ? 1 : 0
  vpc_id = var.vpc_id
  tags = merge(local.common_tags, {
    Name                 = "${var.deployment_name}-sandbox"
    BraintrustSandboxACL = var.deployment_name
  })

  lifecycle {
    precondition {
      condition     = length(local.unrecognized_acl_ids) == 0
      error_message = <<-EOT
        Sandbox Service manages the network ACL for all three supplied subnets by default. At least one subnet uses a custom ACL that this deployment does not recognize (${join(", ", sort(tolist(local.unrecognized_acl_ids)))}). The module has blocked all three associations to avoid replacing your network policy.

        ${local.acl_resolution}
      EOT
    }
    precondition {
      condition     = length(distinct([for subnet in data.aws_subnet.private : subnet.availability_zone])) == 3
      error_message = "Sandbox Service requires three private subnets in distinct availability zones."
    }
  }
}

# Match modules/vpc/sandbox-network.tf using the actual subnet CIDRs.
locals {
  sandbox_acl_rules = concat(
    flatten([for index, subnet in data.aws_subnet.private : [
      for egress in [false, true] : {
        number = 101 + tonumber(index), egress = egress, cidr = subnet.cidr_block, action = "allow", ports = null
      }
    ]]),
    flatten([for index, subnet in data.aws_subnet.data_plane : [
      for rule in [
        { number = 201, egress = false, ports = [9400, 9400] }, # Worker API
        { number = 201, egress = true, ports = [4002, 4002] },  # Forward proxy
        { number = 211, egress = false, ports = [32768, 65535] },
        { number = 211, egress = true, ports = [32768, 65535] },
        { number = 221, egress = false, ports = [443, 443] }, # Discovery
        ] : {
        number = rule.number + tonumber(index), egress = rule.egress, cidr = subnet.cidr_block, action = "allow", ports = rule.ports
      }
    ]]),
    flatten([for index, cidr in [
      one(data.aws_vpc.sandbox[*].cidr_block), "10.0.0.0/8", "172.16.0.0/12",
      "192.168.0.0/16", "169.254.0.0/16", "100.64.0.0/10"
      ] : [
      for egress in [false, true] : {
        number = 300 + index, egress = egress, cidr = cidr, action = "deny", ports = null
      }
    ]]),
    [
      { number = 400, egress = true, cidr = "0.0.0.0/0", action = "allow", ports = [443, 443] },
      { number = 400, egress = false, cidr = "0.0.0.0/0", action = "allow", ports = [1024, 65535] },
    ]
  )
}

resource "aws_network_acl_rule" "sandbox" {
  for_each = { for rule in local.sandbox_acl_rules : "${rule.egress ? "out" : "in"}-${rule.number}" => rule if var.manage_existing_subnet_network_acl }

  network_acl_id = aws_network_acl.sandbox[0].id
  rule_number    = each.value.number
  egress         = each.value.egress
  cidr_block     = each.value.cidr
  rule_action    = each.value.action
  protocol       = each.value.ports == null ? "-1" : "tcp"
  from_port      = each.value.ports == null ? null : each.value.ports[0]
  to_port        = each.value.ports == null ? null : each.value.ports[1]
}

locals {
  conflicting_acl_ids = var.manage_existing_subnet_network_acl ? [
    for id in data.aws_network_acls.custom[0].ids : id if id != aws_network_acl.sandbox[0].id
  ] : []
}

resource "aws_network_acl_association" "sandbox" {
  for_each       = var.manage_existing_subnet_network_acl ? data.aws_subnet.private : {}
  network_acl_id = aws_network_acl.sandbox[0].id
  subnet_id      = each.value.id

  lifecycle {
    precondition {
      condition     = length(local.conflicting_acl_ids) == 0
      error_message = <<-EOT
        Sandbox Service blocked all three subnet associations. At least one subnet uses a custom network ACL (${join(", ", sort(local.conflicting_acl_ids))}) whose ID differs from this deployment's ACL (${aws_network_acl.sandbox[0].id}). Matching tags alone do not establish ownership.

        ${local.acl_resolution}
      EOT
    }
  }

  # Populate the deny-by-default ACL before switching any live subnet.
  depends_on = [aws_network_acl_rule.sandbox]
}
