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

# The ACL ID is unknown on the first plan. Remember which custom ACLs
# predate adoption, so subsequent plans can distinguish our own association.
resource "terraform_data" "initial_custom_acls" {
  count = var.manage_existing_subnet_network_acl ? 1 : 0
  input = sort(data.aws_network_acls.custom[0].ids)

  lifecycle {
    ignore_changes = [input]
  }
}

locals {
  # A deferred subnet lookup can leave the snapshot in state after a failed
  # apply. Allow a retry once the original associations have been released.
  preexisting_acl_ids = var.manage_existing_subnet_network_acl ? setintersection(
    terraform_data.initial_custom_acls[0].input, data.aws_network_acls.custom[0].ids
  ) : toset([])

  acl_resolution = <<-EOT
    To keep your existing ACLs, set sandbox_service_manage_existing_subnet_network_acl = false in the data plane module call and run terraform plan again.

    To transfer management to the data plane module, review the VPC default ACL first. In the configuration that owns the conflicting associations, release only those associations to the VPC default ACL. Keep the subnets and routes intact. Then run a fresh data plane plan.
  EOT
}

resource "aws_network_acl" "sandbox" {
  count  = var.manage_existing_subnet_network_acl ? 1 : 0
  vpc_id = var.vpc_id
  tags   = merge(local.common_tags, { Name = "${var.deployment_name}-sandbox" })

  lifecycle {
    precondition {
      condition     = length(local.preexisting_acl_ids) == 0
      error_message = <<-EOT
        Sandbox Service cannot take over the three supplied subnets. One or more already use a custom network ACL (${join(", ", sort(tolist(local.preexisting_acl_ids)))}). All three must use the VPC default ACL before initial adoption.

        ${local.acl_resolution}
      EOT
    }

    precondition {
      condition     = local.sandbox_subnets_in_distinct_azs
      error_message = "Sandbox Service requires three private subnets in distinct availability zones."
    }

    # Recheck live associations against the resource ID on every plan, before
    # any dependent rules or associations can change.
    postcondition {
      condition     = alltrue([for id in data.aws_network_acls.custom[0].ids : id == self.id])
      error_message = <<-EOT
        Sandbox Service blocked subnet association changes. The following custom network ACLs differ from this deployment's ACL (${self.id}): ${join(", ", sort([for id in data.aws_network_acls.custom[0].ids : id if id != self.id]))}.

        ${local.acl_resolution}
      EOT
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

resource "aws_network_acl_association" "sandbox" {
  for_each       = var.manage_existing_subnet_network_acl ? data.aws_subnet.private : {}
  network_acl_id = aws_network_acl.sandbox[0].id
  subnet_id      = each.value.id

  # Populate the deny-by-default ACL before switching any live subnet.
  depends_on = [aws_network_acl_rule.sandbox]
}
