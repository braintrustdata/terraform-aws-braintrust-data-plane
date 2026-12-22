# Exercise the endpoint lifecycle independently of Brainstore SSM permissions.
mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name       = "bt-test"
  vpc_name              = "main"
  vpc_cidr              = "10.175.0.0/21"
  public_subnet_1_cidr  = "10.175.0.0/24"
  public_subnet_1_az    = "us-east-1a"
  private_subnet_1_cidr = "10.175.1.0/24"
  private_subnet_1_az   = "us-east-1a"
  private_subnet_2_cidr = "10.175.2.0/24"
  private_subnet_2_az   = "us-east-1b"
  private_subnet_3_cidr = "10.175.3.0/24"
  private_subnet_3_az   = "us-east-1c"
}

run "kms_endpoint_allows_only_gateway_https" {
  command = plan

  module {
    source = "./modules/vpc"
  }

  variables {
    kms_endpoint_authorized_security_groups = { Gateway = "sg-0123456789abcdef0" }
  }

  assert {
    condition = (
      aws_vpc_endpoint.kms[0].vpc_endpoint_type == "Interface" &&
      aws_vpc_endpoint.kms[0].private_dns_enabled &&
      aws_vpc_endpoint.kms[0].service_name == "com.amazonaws.us-east-1.kms" &&
      toset(keys(aws_vpc_security_group_ingress_rule.kms_endpoint_https)) == toset(["Gateway"])
    )
    error_message = "The managed VPC must provide private KMS access scoped to the Gateway."
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.kms_endpoint_https["Gateway"].referenced_security_group_id == "sg-0123456789abcdef0" &&
      aws_vpc_security_group_ingress_rule.kms_endpoint_https["Gateway"].ip_protocol == "tcp" &&
      aws_vpc_security_group_ingress_rule.kms_endpoint_https["Gateway"].from_port == 443 &&
      aws_vpc_security_group_ingress_rule.kms_endpoint_https["Gateway"].to_port == 443
    )
    error_message = "The KMS endpoint must admit TCP port 443 from the Gateway task security group."
  }
}

run "ssm_default_keeps_all_endpoints" {
  command = plan

  module {
    source = "./modules/vpc"
  }

  variables {
    enable_brainstore_ec2_ssm           = true
    create_secrets_manager_vpc_endpoint = false
  }

  assert {
    condition     = length(aws_vpc_endpoint.ec2_ssm_endpoint) == 3
    error_message = "SSM endpoints must respect both SSM enablement and endpoint opt-out."
  }

  assert {
    condition     = length(aws_vpc_endpoint.kms) == 0 && length(aws_security_group.kms_endpoint) == 0
    error_message = "A VPC without a Gateway caller must omit the KMS endpoint and its security group."
  }

  assert {
    condition     = length(aws_vpc_endpoint.secrets_manager) == 0
    error_message = "SSM settings must not change Secrets Manager endpoint creation."
  }

  assert {
    condition     = length(aws_security_group.vpc_endpoints_tls) == 1
    error_message = "Keep the shared security group exactly when an interface endpoint needs it."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "SSM settings must preserve the S3 gateway endpoint."
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.ec2_ssm_endpoint)) == toset(["ssm", "ssmmessages", "ec2messages"])
    error_message = "Preserve the existing SSM endpoint resource keys for upgrades."
  }
}

run "ssm_opt_out_keeps_secrets_manager" {
  command = plan

  module {
    source = "./modules/vpc"
  }

  variables {
    enable_brainstore_ec2_ssm           = true
    create_secrets_manager_vpc_endpoint = true
    create_ssm_vpc_endpoints            = false
  }

  assert {
    condition     = length(aws_vpc_endpoint.ec2_ssm_endpoint) == 0
    error_message = "SSM endpoints must respect both SSM enablement and endpoint opt-out."
  }

  assert {
    condition     = length(aws_vpc_endpoint.secrets_manager) == 1
    error_message = "SSM settings must not change Secrets Manager endpoint creation."
  }

  assert {
    condition     = length(aws_security_group.vpc_endpoints_tls) == 1
    error_message = "Keep the shared security group exactly when an interface endpoint needs it."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "SSM settings must preserve the S3 gateway endpoint."
  }
}

run "ssm_opt_out_removes_unused_security_group" {
  command = plan

  module {
    source = "./modules/vpc"
  }

  variables {
    enable_brainstore_ec2_ssm           = true
    create_secrets_manager_vpc_endpoint = false
    create_ssm_vpc_endpoints            = false
  }

  assert {
    condition     = length(aws_vpc_endpoint.ec2_ssm_endpoint) == 0
    error_message = "SSM endpoints must respect both SSM enablement and endpoint opt-out."
  }

  assert {
    condition     = length(aws_vpc_endpoint.secrets_manager) == 0
    error_message = "SSM settings must not change Secrets Manager endpoint creation."
  }

  assert {
    condition     = length(aws_security_group.vpc_endpoints_tls) == 0
    error_message = "Keep the shared security group exactly when an interface endpoint needs it."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "SSM settings must preserve the S3 gateway endpoint."
  }
}

run "ssm_disabled_keeps_secrets_manager" {
  command = plan

  module {
    source = "./modules/vpc"
  }

  variables {
    enable_brainstore_ec2_ssm           = false
    create_secrets_manager_vpc_endpoint = true
  }

  assert {
    condition     = length(aws_vpc_endpoint.ec2_ssm_endpoint) == 0
    error_message = "SSM endpoints must respect both SSM enablement and endpoint opt-out."
  }

  assert {
    condition     = length(aws_vpc_endpoint.secrets_manager) == 1
    error_message = "SSM settings must not change Secrets Manager endpoint creation."
  }

  assert {
    condition     = length(aws_security_group.vpc_endpoints_tls) == 1
    error_message = "Keep the shared security group exactly when an interface endpoint needs it."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "SSM settings must preserve the S3 gateway endpoint."
  }
}

run "ssm_disabled_creates_no_interface_endpoints" {
  command = plan

  module {
    source = "./modules/vpc"
  }

  variables {
    enable_brainstore_ec2_ssm           = false
    create_secrets_manager_vpc_endpoint = false
  }

  assert {
    condition     = length(aws_vpc_endpoint.ec2_ssm_endpoint) == 0
    error_message = "SSM endpoints must respect both SSM enablement and endpoint opt-out."
  }

  assert {
    condition     = length(aws_vpc_endpoint.secrets_manager) == 0
    error_message = "SSM settings must not change Secrets Manager endpoint creation."
  }

  assert {
    condition     = length(aws_security_group.vpc_endpoints_tls) == 0
    error_message = "Keep the shared security group exactly when an interface endpoint needs it."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "SSM settings must preserve the S3 gateway endpoint."
  }
}

run "both_endpoint_families_enabled" {
  command = plan

  module {
    source = "./modules/vpc"
  }

  variables {
    enable_brainstore_ec2_ssm           = true
    create_secrets_manager_vpc_endpoint = true
    create_ssm_vpc_endpoints            = true
  }

  assert {
    condition     = length(aws_vpc_endpoint.ec2_ssm_endpoint) == 3
    error_message = "SSM endpoints must respect both SSM enablement and endpoint opt-out."
  }

  assert {
    condition     = length(aws_vpc_endpoint.secrets_manager) == 1
    error_message = "SSM settings must not change Secrets Manager endpoint creation."
  }

  assert {
    condition     = length(aws_security_group.vpc_endpoints_tls) == 1
    error_message = "Keep the shared security group exactly when an interface endpoint needs it."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "SSM settings must preserve the S3 gateway endpoint."
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.ec2_ssm_endpoint)) == toset(["ssm", "ssmmessages", "ec2messages"])
    error_message = "Preserve the existing SSM endpoint resource keys for upgrades."
  }
}


run "api_task_subnets_have_private_routes_and_endpoints" {
  command = apply
  module { source = "./modules/vpc" }

  variables {
    api_task_secondary_cidr             = "10.176.0.0/19"
    endpoint_authorized_security_groups = { API = "sg-0123456789abcdef0" }
    create_secrets_manager_vpc_endpoint = true
  }

  assert {
    condition = toset([for subnet in aws_subnet.api_task : "${subnet.cidr_block}:${subnet.availability_zone}"]) == toset([
      "10.176.0.0/21:us-east-1a",
      "10.176.8.0/21:us-east-1b",
      "10.176.16.0/21:us-east-1c",
    ])
    error_message = "The secondary block must provide a distinct private subnet in each API availability zone."
  }

  assert {
    condition     = keys(aws_route_table_association.api_task) == keys(aws_subnet.api_task)
    error_message = "Every dedicated API task subnet must receive the private route table."
  }

  assert {
    condition     = one(aws_security_group.vpc_endpoints_tls[0].ingress).security_groups == toset(values(var.endpoint_authorized_security_groups))
    error_message = "The API task security group must retain access to Secrets Manager regardless of task CIDR."
  }
}

run "replace_api_task_secondary_cidr" {
  command = plan
  module { source = "./modules/vpc" }

  variables {
    api_task_secondary_cidr             = "10.177.0.0/19"
    endpoint_authorized_security_groups = { API = "sg-0123456789abcdef0" }
    create_secrets_manager_vpc_endpoint = true
  }

  assert {
    condition = (
      toset(keys(aws_subnet.api_task)) == toset(["10.177.0.0/21", "10.177.8.0/21", "10.177.16.0/21"]) &&
      keys(aws_route_table_association.api_task) == keys(aws_subnet.api_task) &&
      alltrue([for cidr, subnet in aws_subnet.api_task : subnet.cidr_block == cidr])
    )
    error_message = "Changing the CIDR must plan all three replacement subnets and route associations keyed by their new CIDRs."
  }

  assert {
    condition     = one(aws_security_group.vpc_endpoints_tls[0].ingress).security_groups == toset(values(var.endpoint_authorized_security_groups))
    error_message = "The existing and replacement tasks must use the same endpoint access rule during rotation."
  }
}
