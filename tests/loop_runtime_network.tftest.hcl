mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-0123456789abcdef0" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}
mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  # Lambda MicroVM sandboxes, as v7 stacks pin them before upgrading. Sandbox
  # Service behavior is covered in sandbox_service_network.tftest.hcl.
  create_sandbox_service      = false
  enable_sandbox_service      = false
  create_loop_runtime_microvm = true
  braintrust_org_name         = "test-org"
  primary_org_name            = "test-org"
  deployment_name             = "bt-test"
  brainstore_license_key      = "test-license"
  enable_loop_runtime         = true
}

run "loop_private_endpoint" {
  command = plan
  variables { create_loop_runtime_sandbox_ca_key = true }

  override_resource {
    target          = module.loop_runtime_ecs[0].aws_security_group.task
    override_during = plan
    values          = { id = "sg-0abcdef0123456789" }
  }

  assert {
    condition     = output.loop_runtime_task_security_group_id == "sg-0abcdef0123456789"
    error_message = "The root must expose the security group attached to Loop runtime tasks."
  }

  assert {
    condition     = length(module.loop_runtime_ecs) == 1 && length(module.loop_runtime_sandbox_aws_microvm) == 1
    error_message = "Loop must create the runtime and MicroVM modules."
  }
  assert {
    condition     = module.loop_runtime_sandbox_ca_key.key != null
    error_message = "The opt-in must provision a dedicated wrapping key for Loop."
  }
  assert {
    condition = (
      toset(keys(local.main_vpc_kms_authorized_security_groups)) == toset(["Gateway", "Loop Runtime"]) &&
      local.main_vpc_kms_authorized_security_groups["Loop Runtime"] == "sg-0abcdef0123456789"
    )
    error_message = "A managed CA key must give Loop task security group access to the managed KMS endpoint alongside Gateway."
  }
}

run "loop_with_existing_sandbox_vpc_dns_firewall" {
  command = plan
  variables {
    loop_runtime_sandbox_existing_vpc_id                  = "vpc-0123456789abcdef0"
    loop_runtime_sandbox_existing_private_subnet_1_id     = "subnet-0123456789abcdef0"
    loop_runtime_sandbox_existing_private_subnet_2_id     = "subnet-0123456789abcdef1"
    loop_runtime_sandbox_existing_private_subnet_3_id     = "subnet-0123456789abcdef2"
    loop_runtime_sandbox_manage_existing_vpc_dns_firewall = true
  }
}

# The fresh-deployment ordering regression is checked by
# scripts/check-loop-network-dependencies. Mocked plans cannot establish that a
# Lambda invocation actually has PostgreSQL connectivity at invocation time.
run "loop_with_private_gateway" {
  command = plan

  assert {
    condition     = length(module.loop_runtime_ecs) == 1 && module.loop_runtime_sandbox_ca_key.key == null
    error_message = "Enabling Loop by itself must leave managed CA key ownership unchanged."
  }
  assert {
    condition     = toset(keys(local.main_vpc_kms_authorized_security_groups)) == toset(["Gateway"])
    error_message = "The KMS endpoint must admit only Gateway when Loop has no CA key and ECS Exec is disabled."
  }
}

run "loop_exec_uses_the_private_kms_endpoint_without_a_ca_key" {
  command = plan

  variables {
    loop_runtime_enable_execute_command = true
  }

  override_resource {
    target          = module.loop_runtime_ecs[0].aws_security_group.task
    override_during = plan
    values          = { id = "sg-0abcdef0123456789" }
  }

  assert {
    condition = (
      local.loop_runtime_sandbox_ca_kms_key == null &&
      toset(keys(local.main_vpc_kms_authorized_security_groups)) == toset(["Gateway", "Loop Runtime"]) &&
      local.main_vpc_kms_authorized_security_groups["Loop Runtime"] == "sg-0abcdef0123456789"
    )
    error_message = "Loop tasks with ECS Exec enabled must have a network path to decrypt their sessions even without a sandbox CA key."
  }
}

run "loop_disabled_with_private_gateway" {
  command = plan
  variables {
    enable_loop_runtime = false
  }

  assert {
    condition     = output.loop_runtime_task_security_group_id == null
    error_message = "The Loop runtime security group output must be null when Loop is disabled."
  }
  assert {
    condition     = length(module.loop_runtime_ecs) == 0 && length(module.gateway_ecs) == 1
    error_message = "Disabling Loop must retain the gateway."
  }
  assert {
    condition     = module.loop_runtime_sandbox_ca_key.key == null
    error_message = "A deployment without Loop must skip the sandbox CA key by default."
  }
}

run "retain_the_sandbox_ca_key_with_loop_disabled" {
  command = plan
  variables {
    enable_loop_runtime                = false
    create_loop_runtime_sandbox_ca_key = true
  }
  assert {
    condition     = length(module.loop_runtime_ecs) == 0 && module.loop_runtime_sandbox_ca_key.key != null
    error_message = "A retained sandbox CA key must outlive the Loop service."
  }
  assert {
    condition     = toset(keys(local.main_vpc_kms_authorized_security_groups)) == toset(["Gateway"])
    error_message = "The KMS endpoint must retain Gateway access when Loop is disabled."
  }
}

run "use_a_caller_owned_sandbox_ca_key" {
  command = plan
  variables {
    existing_loop_runtime_sandbox_ca_kms_key = { arn = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222" }
  }
  assert {
    condition     = module.loop_runtime_sandbox_ca_key.key == null
    error_message = "Supplying a dedicated CA key must skip managed key creation."
  }
  assert {
    condition     = local.loop_runtime_sandbox_ca_kms_key.arn == var.existing_loop_runtime_sandbox_ca_kms_key.arn
    error_message = "Loop must receive the caller-owned CA key."
  }
  assert {
    condition     = toset(keys(local.main_vpc_kms_authorized_security_groups)) == toset(["Gateway", "Loop Runtime"])
    error_message = "Loop must also have endpoint access with a caller-owned CA key in the managed VPC."
  }
}

run "keep_kms_networking_caller_owned_in_an_existing_main_vpc" {
  command = plan
  variables {
    create_vpc                               = false
    existing_vpc_id                          = "vpc-0123456789abcdef0"
    existing_private_subnet_1_id             = "subnet-11111111111111111"
    existing_private_subnet_2_id             = "subnet-22222222222222222"
    existing_private_subnet_3_id             = "subnet-33333333333333333"
    existing_public_subnet_1_id              = "subnet-44444444444444444"
    existing_loop_runtime_sandbox_ca_kms_key = { arn = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222" }
  }

  assert {
    condition     = length(module.main_vpc) == 0 && length(local.main_vpc_kms_authorized_security_groups) == 0 && length(module.loop_runtime_ecs) == 1
    error_message = "Loop with a caller-owned VPC and CA key must plan without a module-managed KMS endpoint."
  }
}

run "rejects_both_sandbox_ca_key_inputs" {
  command = plan
  variables {
    create_loop_runtime_sandbox_ca_key       = true
    existing_loop_runtime_sandbox_ca_kms_key = { arn = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222" }
  }
  expect_failures = [var.create_loop_runtime_sandbox_ca_key]
}

run "rejects_malformed_sandbox_ca_key_arn" {
  command = plan
  variables {
    existing_loop_runtime_sandbox_ca_kms_key = { arn = "alias/sandbox-ca" }
  }
  expect_failures = [var.existing_loop_runtime_sandbox_ca_kms_key]
}

run "rejects_sandbox_ca_key_in_extra_env_vars" {
  command = plan
  variables {
    loop_runtime_extra_env_vars = {
      LOOP_SANDBOX_CA_KMS_KEY = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222"
    }
  }
  expect_failures = [var.loop_runtime_extra_env_vars]
}

run "rejects_empty_existing_sandbox_subnet_1_id" {
  command = plan
  variables {
    loop_runtime_sandbox_existing_vpc_id              = "vpc-0123456789abcdef0"
    loop_runtime_sandbox_existing_private_subnet_1_id = ""
    loop_runtime_sandbox_existing_private_subnet_2_id = "subnet-0123456789abcdef1"
    loop_runtime_sandbox_existing_private_subnet_3_id = "subnet-0123456789abcdef2"
  }
  expect_failures = [var.loop_runtime_sandbox_existing_private_subnet_1_id]
}

run "rejects_empty_existing_sandbox_subnet_2_id" {
  command = plan
  variables {
    loop_runtime_sandbox_existing_vpc_id              = "vpc-0123456789abcdef0"
    loop_runtime_sandbox_existing_private_subnet_1_id = "subnet-0123456789abcdef0"
    loop_runtime_sandbox_existing_private_subnet_2_id = " "
    loop_runtime_sandbox_existing_private_subnet_3_id = "subnet-0123456789abcdef2"
  }
  expect_failures = [var.loop_runtime_sandbox_existing_private_subnet_2_id]
}

run "rejects_empty_existing_sandbox_subnet_3_id" {
  command = plan
  variables {
    loop_runtime_sandbox_existing_vpc_id              = "vpc-0123456789abcdef0"
    loop_runtime_sandbox_existing_private_subnet_1_id = "subnet-0123456789abcdef0"
    loop_runtime_sandbox_existing_private_subnet_2_id = "subnet-0123456789abcdef1"
    loop_runtime_sandbox_existing_private_subnet_3_id = "  "
  }
  expect_failures = [var.loop_runtime_sandbox_existing_private_subnet_3_id]
}

run "rejects_internet_sandbox_egress" {
  command = plan
  variables {
    loop_runtime_sandbox_egress_mode = "internet"
  }
  expect_failures = [var.loop_runtime_sandbox_egress_mode]
}

run "loop_runtime_version_override_pins_image" {
  command = plan
  variables {
    loop_runtime_version_override = "v1.2.3"
  }
  override_data {
    target = module.loop_runtime_sandbox_aws_microvm[0].data.http.microvm_artifact_version
    values = { status_code = 200, response_body = "microvm/loop-runtime/versions/v1.2.3.zip" }
  }
  assert {
    condition     = local.loop_runtime_version == "v1.2.3"
    error_message = "loop_runtime_version_override must pin the Loop runtime version."
  }
}

run "accepts_custom_scaling_targets" {
  command = plan
  variables {
    loop_runtime_target_cpu_utilization    = 65
    loop_runtime_target_memory_utilization = 75
  }
}
