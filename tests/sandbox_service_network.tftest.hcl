mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_network_acls" {
    defaults = { ids = [] }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-0123456789abcdef0" }
  }
}
mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  braintrust_org_name    = "test-org"
  primary_org_name       = "test-org"
  deployment_name        = "bt-test"
  brainstore_license_key = "test-license"
  enable_loop_runtime    = true
}

run "firecracker_by_default" {
  command = plan
  assert {
    condition = (
      length(module.sandbox_service) == 1 &&
      length(module.loop_runtime_sandbox_aws_microvm) == 0 &&
      length(module.loop_runtime_ecs) == 1 &&
      local.loop_runtime_version == jsondecode(file("${path.module}/modules/loop-runtime-ecs/VERSIONS.json"))["loop-runtime"]
    )
    error_message = "Enabling Loop Runtime must default to Sandbox Service without Lambda sandbox infrastructure."
  }
}

run "existing_lambda_deployment_keeps_microvms_with_pinned_flags" {
  command = plan
  variables {
    create_sandbox_service      = false
    enable_sandbox_service      = false
    create_loop_runtime_microvm = true
  }
  assert {
    condition = (
      length(module.sandbox_service) == 0 &&
      length(module.loop_runtime_sandbox_aws_microvm) == 1 &&
      length(module.loop_runtime_ecs) == 1 &&
      output.sandbox_service_client_tls_secret_arn == null &&
      output.sandbox_service_checkpoint_store == null
    )
    error_message = "Pinning the v7 values must keep an existing Loop deployment on its Lambda backend, with no checkpoint bucket."
  }
}

run "service_replaces_lambda_in_managed_vpc" {
  command = plan
  variables {
    create_loop_runtime_microvm      = false
    s3_vpc_endpoint_resource_org_ids = ["o-1234567890"]
    create_sandbox_service           = true
    enable_sandbox_service           = true
  }
  assert {
    condition = (
      length(module.sandbox_service) == 1 &&
      length(module.loop_runtime_sandbox_aws_microvm) == 0 &&
      length(module.loop_runtime_ecs) == 1 &&
      output.loop_runtime_microvm_image_arn == null
    )
    error_message = "The hard cutover must replace Lambda infrastructure and retain one Loop Runtime service."
  }
}

run "service_reads_a_created_license_with_the_deployment_key" {
  command = plan
  variables {
    create_sandbox_service = true
    enable_sandbox_service = true
    kms_key_arn            = "arn:aws:kms:us-east-1:123456789012:key/deployment"
  }
  assert {
    condition     = local.create_brainstore_license_secret && local.sandbox_service_license_kms_key_arn == var.kms_key_arn
    error_message = "The installer must decrypt a module-created license with the deployment key."
  }
}

run "service_reads_an_existing_license_with_its_key" {
  command = plan
  variables {
    create_sandbox_service                 = true
    enable_sandbox_service                 = true
    existing_brainstore_license_key_secret = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-license", kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/license" }
  }
  override_data {
    target = data.aws_secretsmanager_secret_versions.brainstore_license_key[0]
    values = { versions = [{ version_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", version_stages = ["AWSCURRENT"] }] }
  }
  assert {
    condition     = local.sandbox_service_license_kms_key_arn == "arn:aws:kms:us-east-1:123456789012:key/license"
    error_message = "The installer must decrypt an existing license with the caller's key."
  }
}

run "service_reads_an_existing_license_with_the_default_key" {
  command = plan
  variables {
    create_sandbox_service                 = true
    enable_sandbox_service                 = true
    existing_brainstore_license_key_secret = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:existing-license" }
  }
  override_data {
    target = data.aws_secretsmanager_secret_versions.brainstore_license_key[0]
    values = { versions = [{ version_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", version_stages = ["AWSCURRENT"] }] }
  }
  assert {
    condition     = local.sandbox_service_license_kms_key_arn == null
    error_message = "A license on the AWS-managed Secrets Manager key needs no extra KMS grant."
  }
}

run "exposes_client_tls_secret_arn" {
  command = plan
  variables {
    create_sandbox_service = true
    enable_sandbox_service = true
  }
  override_module {
    target = module.sandbox_service
    outputs = {
      endpoint                         = "https://nodes.bt-test.sandbox.internal:9400"
      cluster_name                     = "bt-test-sandbox-service"
      client_tls_secret_arn            = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-sandbox-service-client-tls"
      worker_security_group_id         = "sg-0123456789abcdef0"
      egress_gateway_security_group_id = "sg-0123456789abcdef1"
      egress_gateway_target_group_arn  = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-sandbox-eg/2222222222222222"
      egress_gateway_dns_name          = "sandbox-egress.example.internal"
      sandbox_image                    = "public.ecr.aws/braintrust/codex-runtime:test"
      kubernetes_api_url               = "https://eks.example.internal"
      kubernetes_ca                    = "test-ca"
    }
  }
  assert {
    condition     = output.sandbox_service_client_tls_secret_arn == "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-sandbox-service-client-tls"
    error_message = "Root callers must receive the Sandbox Service client TLS secret ARN required by the mTLS endpoint."
  }
}

run "service_in_existing_vpc" {
  command = plan
  variables {
    create_sandbox_service                       = true
    enable_sandbox_service                       = true
    create_vpc                                   = false
    existing_vpc_id                              = "vpc-0123456789abcdef0"
    existing_private_subnet_1_id                 = "subnet-0123456789abcdef0"
    existing_private_subnet_2_id                 = "subnet-0123456789abcdef1"
    existing_private_subnet_3_id                 = "subnet-0123456789abcdef2"
    existing_public_subnet_1_id                  = "subnet-0123456789abcdef3"
    sandbox_service_existing_private_subnet_1_id = "subnet-worker-one"
    sandbox_service_existing_private_subnet_2_id = "subnet-worker-two"
    sandbox_service_existing_private_subnet_3_id = "subnet-worker-three"
  }
  assert {
    condition = (
      var.sandbox_service_manage_existing_subnet_network_acl &&
      length(module.main_vpc) == 0 &&
      length(module.sandbox_service) == 1 &&
      local.main_vpc_private_subnet_ids == ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"]
    )
    error_message = "Existing VPCs must default to managing the dedicated ACL and reuse application subnets for the proxy."
  }
}

run "existing_vpc_can_retain_external_acl" {
  command = plan
  variables {
    sandbox_service_manage_existing_subnet_network_acl = false
    create_sandbox_service                             = true
    enable_sandbox_service                             = true
    create_vpc                                         = false
    existing_vpc_id                                    = "vpc-0123456789abcdef0"
    existing_private_subnet_1_id                       = "subnet-0123456789abcdef0"
    existing_private_subnet_2_id                       = "subnet-0123456789abcdef1"
    existing_private_subnet_3_id                       = "subnet-0123456789abcdef2"
    existing_public_subnet_1_id                        = "subnet-0123456789abcdef3"
    sandbox_service_existing_private_subnet_1_id       = "subnet-worker-one"
    sandbox_service_existing_private_subnet_2_id       = "subnet-worker-two"
    sandbox_service_existing_private_subnet_3_id       = "subnet-worker-three"
  }
  override_data {
    target = module.sandbox_service[0].data.aws_network_acls.custom[0]
    values = { ids = ["acl-external"] }
  }
  assert {
    condition     = length(module.sandbox_service) == 1 && length(module.main_vpc) == 0
    error_message = "Opting out of ACL management must retain Sandbox Service."
  }
}

run "sandbox_flags_have_no_effect_without_loop" {
  command = plan
  variables {
    enable_loop_runtime = false
  }
  assert {
    condition     = length(module.sandbox_service) == 0 && length(module.loop_runtime_sandbox_aws_microvm) == 0 && length(module.main_vpc[0].sandbox_private_subnet_ids) == 0 && output.sandbox_service_checkpoint_store == null
    error_message = "The default sandbox flags must not create sandbox infrastructure without Loop Runtime."
  }
}

# Staged migration: deploy the fleet beside Lambda, switch Loop while keeping the
# MicroVM infrastructure, then remove it in a later apply.

run "rejects_enable_without_create" {
  command = plan
  variables {
    create_sandbox_service      = false
    create_loop_runtime_microvm = true
  }
  expect_failures = [var.enable_sandbox_service]
}
run "staged_fleet_keeps_loop_on_lambda" {
  command = plan
  variables {
    create_sandbox_service      = true
    enable_sandbox_service      = false
    create_loop_runtime_microvm = true
  }
  assert {
    condition = (
      length(module.sandbox_service) == 1 &&
      length(module.main_vpc[0].sandbox_private_subnet_ids) == 3 &&
      length(module.loop_runtime_sandbox_aws_microvm) == 1 &&
      length(aws_vpc_security_group_egress_rule.sandbox_egress_gateway_to_loop) == 1 &&
      output.sandbox_service_cluster_name != null &&
      output.sandbox_service_checkpoint_store != null &&
      toset(keys(local.sandbox_egress_gateway_target_group_arns)) == toset(["Loop Sandbox Egress Gateway"]) &&
      toset(keys(local.sandbox_egress_gateway_security_groups)) == toset(["Loop Sandbox Egress Gateway"])
    )
    error_message = "create_sandbox_service must deploy the fleet and its checkpoint bucket without changing Loop's target groups while Loop keeps its Lambda sandboxes."
  }
}

run "switch_retains_microvm_infrastructure" {
  command = plan
  variables {
    create_sandbox_service      = true
    enable_sandbox_service      = true
    create_loop_runtime_microvm = true
  }
  assert {
    condition = (
      length(module.sandbox_service) == 1 &&
      length(module.loop_runtime_sandbox_aws_microvm) == 1 &&
      toset(keys(local.sandbox_egress_gateway_target_group_arns)) == toset(["Loop Sandbox Egress Gateway", "Sandbox Service egress gateway"]) &&
      toset(keys(local.sandbox_egress_gateway_security_groups)) == toset(["Loop Sandbox Egress Gateway", "Sandbox Service egress gateway"])
    )
    error_message = "The Lambda infrastructure and its egress path to Loop must stay until create_loop_runtime_microvm is false."
  }
}

run "removing_microvm_requires_sandbox_service" {
  command = plan
  variables {
    create_sandbox_service      = false
    enable_sandbox_service      = false
    create_loop_runtime_microvm = false
  }
  expect_failures = [var.create_loop_runtime_microvm]
}

run "switch_can_remove_microvm_explicitly" {
  command = plan
  variables {
    create_sandbox_service      = true
    enable_sandbox_service      = true
    create_loop_runtime_microvm = false
  }
  assert {
    condition     = length(module.sandbox_service) == 1 && length(module.loop_runtime_sandbox_aws_microvm) == 0 && toset(keys(local.sandbox_egress_gateway_target_group_arns)) == toset(["Sandbox Service egress gateway"]) && toset(keys(local.sandbox_egress_gateway_security_groups)) == toset(["Sandbox Service egress gateway"])
    error_message = "create_loop_runtime_microvm = false must remove the Lambda infrastructure and its egress path once Loop uses Sandbox Service."
  }
}

run "new_loop_deployment_never_creates_microvm_infrastructure" {
  command = plan
  variables {
    create_loop_runtime_microvm = false
    enable_loop_runtime         = true
    create_sandbox_service      = true
    enable_sandbox_service      = true
  }
  assert {
    condition = (
      length(module.loop_runtime_ecs) == 1 &&
      length(module.sandbox_service) == 1 &&
      length(module.loop_runtime_sandbox_aws_microvm) == 0
    )
    error_message = "A new Loop deployment on Sandbox Service must not create Lambda sandbox infrastructure."
  }
}
