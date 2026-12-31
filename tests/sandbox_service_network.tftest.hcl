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

run "loop_runs_on_sandbox_service" {
  command = plan
  variables { s3_vpc_endpoint_resource_org_ids = ["o-1234567890"] }
  assert {
    condition = (
      length(module.sandbox_service) == 1 &&
      length(module.main_vpc[0].sandbox_private_subnet_ids) == 3 &&
      length(module.loop_runtime_ecs) == 1 &&
      length(aws_vpc_security_group_egress_rule.sandbox_egress_gateway_to_loop) == 1 &&
      output.sandbox_service_checkpoint_store != null &&
      local.loop_runtime_version == jsondecode(file("${path.module}/modules/loop-runtime-ecs/VERSIONS.json"))["loop-runtime"]
    )
    error_message = "Enabling Loop Runtime must deploy Sandbox Service with its subnets, checkpoint bucket and egress path."
  }
}

run "service_reads_a_created_license_with_the_deployment_key" {
  command = plan
  variables {
    kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/deployment"
  }
  assert {
    condition     = local.create_brainstore_license_secret && local.sandbox_service_license_kms_key_arn == var.kms_key_arn
    error_message = "The installer must decrypt a module-created license with the deployment key."
  }
}

run "service_reads_an_existing_license_with_its_key" {
  command = plan
  variables {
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

run "no_sandbox_infrastructure_without_loop" {
  command = plan
  variables {
    enable_loop_runtime = false
  }
  assert {
    condition     = length(module.sandbox_service) == 0 && length(module.main_vpc[0].sandbox_private_subnet_ids) == 0 && output.sandbox_service_checkpoint_store == null
    error_message = "Sandbox Service must not be created without Loop Runtime."
  }
}
