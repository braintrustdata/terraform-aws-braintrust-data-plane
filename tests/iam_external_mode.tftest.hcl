# External IAM mode (create_iam = false): what it rejects, and how it checks that
# security owns the roles it looks up, and how the ownership marker fails a later
# change to create_iam.
#
# The lookups use the mock's role, which carries the customer owner tag and the
# region and input-hash tags that security's standalone call sets. The hash is
# the one for this file's inputs: a quarantine VPC, an existing quarantine VPC ID
# and Brainstore export, which the root enables by default and modules/iam
# doesn't. Module-level runs inherit those inputs from the variables block, so
# they hash the same. A run that needs a different tag, ARN or profile role
# overrides one lookup, or every lookup. A mocked
# plan can't see which AWS write permissions a stack needs, so
# scripts/check-external-mode-plan reads the plan that
# plans_external_mode_without_iam_writers emits and fails on any IAM writer.

mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }

  # An apply fills computed strings with random text, and the provider validates
  # some of them as ARNs.
  mock_data "aws_eks_cluster" {
    defaults = { identity = [{ oidc = [{ issuer = "https://oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE" }] }] }
  }
  mock_data "aws_secretsmanager_secret_versions" {
    defaults = {
      versions = [{ version_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", version_stages = ["AWSCURRENT"] }]
    }
  }
  mock_resource "aws_appautoscaling_policy" {
    defaults = { arn = "arn:aws:autoscaling:us-east-1:123456789012:scalingPolicy:00000000-0000-0000-0000-000000000000:resource/ecs/service/mock:policyName/mock" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-east-1:123456789012:rule/mock" }
  }
  mock_resource "aws_elasticache_cluster" {
    defaults = { cache_nodes = [{ id = "0001", address = "mock.cache.internal", port = 6379, availability_zone = "us-east-1a" }] }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/managed" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/managed" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      arn        = "arn:aws:lambda:us-east-1:123456789012:function:mock"
      invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:mock/invocations"
    }
  }
  mock_resource "aws_lambda_invocation" {
    defaults = { result = "{\"status\":\"complete\"}" }
  }
  mock_resource "aws_lambda_layer_version" {
    defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:layer:mock:1" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/mock/1234567890123456" }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/mock/1234567890123456/1234567890123456" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/mock/1234567890123456" }
  }

  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock-bucket" }
  }

  mock_data "aws_iam_role" {
    defaults = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "c62048025f794f31ed053358d14e745b3d0f6b5adc77c3547e36b742be741d59"
      }
    }
  }
  mock_data "aws_iam_instance_profile" {
    defaults = {
      arn      = "arn:aws:iam::123456789012:instance-profile/mock"
      path     = "/"
      role_arn = "arn:aws:iam::123456789012:role/mock"
    }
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

  create_iam               = false
  brainstore_enable_export = true

  create_vpc                   = false
  existing_vpc_id              = "vpc-12345678"
  existing_private_subnet_1_id = "subnet-11111111"
  existing_private_subnet_2_id = "subnet-22222222"
  existing_private_subnet_3_id = "subnet-33333333"
  existing_public_subnet_1_id  = "subnet-44444444"

  enable_quarantine_vpc                   = true
  existing_quarantine_vpc_id              = "vpc-87654321"
  existing_quarantine_private_subnet_1_id = "subnet-55555555"
  existing_quarantine_private_subnet_2_id = "subnet-66666666"
  existing_quarantine_private_subnet_3_id = "subnet-77777777"
}

# The mock returns one role ARN for every lookup, and the KMS module wants the
# Auto Scaling service-linked role's ARN.
override_data {
  target = module.kms[0].data.aws_iam_role.autoscaling_service_linked_role
  values = { arn = "arn:aws:iam::123456789012:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling" }
}

# The two PrivateLink rejections below still plan the subnet lookups.
override_data {
  target = data.aws_subnet.quarantine_privatelink_main[0]
  values = { vpc_id = "vpc-12345678", availability_zone = "us-east-1a" }
}

override_data {
  target = data.aws_subnet.quarantine_privatelink_main[1]
  values = { vpc_id = "vpc-12345678", availability_zone = "us-east-1b" }
}

override_data {
  target = data.aws_subnet.quarantine_privatelink_main[2]
  values = { vpc_id = "vpc-12345678", availability_zone = "us-east-1c" }
}

override_data {
  target = data.aws_subnet.quarantine_privatelink_quarantine[0]
  values = { vpc_id = "vpc-87654321", availability_zone = "us-east-1a" }
}

override_data {
  target = data.aws_subnet.quarantine_privatelink_quarantine[1]
  values = { vpc_id = "vpc-87654321", availability_zone = "us-east-1b" }
}

override_data {
  target = data.aws_subnet.quarantine_privatelink_quarantine[2]
  values = { vpc_id = "vpc-87654321", availability_zone = "us-east-1c" }
}

run "plans_external_mode_without_iam_writers" {
  command = plan

  assert {
    condition     = terraform_data.iam_ownership_mode.input == false
    error_message = "External mode must create the ownership marker, recording create_iam = false."
  }

  assert {
    condition = (
      module.iam.api_handler_role_arn == "arn:aws:iam::123456789012:role/mock"
      && module.iam.brainstore_instance_profile_arn == "arn:aws:iam::123456789012:instance-profile/mock"
      && module.iam.db_monitoring_role_arn == "arn:aws:iam::123456789012:role/mock"
    )
    error_message = "External mode must wire consumers to the looked-up roles and profile."
  }
}

run "plans_greenfield_stack_with_customer_tagged_roles" {
  command = plan

  variables {
    override_iam_names = {
      "role.api_handler" = { name = "example-api", path = "/security/" }
    }
    existing_iam = {
      "role.gateway_task" = { arn = "arn:aws:iam::123456789012:role/security/example-gateway" }
    }
  }

  override_data {
    target = module.iam.data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/security/example-api"
      path = "/security/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "c62048025f794f31ed053358d14e745b3d0f6b5adc77c3547e36b742be741d59"
      }
    }
  }

  override_data {
    target = module.iam.data.aws_iam_role.external["gateway_task"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/security/example-gateway"
      path = "/security/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "c62048025f794f31ed053358d14e745b3d0f6b5adc77c3547e36b742be741d59"
      }
    }
  }

  assert {
    condition = (
      module.iam.api_handler_role_arn == "arn:aws:iam::123456789012:role/security/example-api"
      && module.iam.gateway_task_role_arn == "arn:aws:iam::123456789012:role/security/example-gateway"
    )
    error_message = "Sparse overrides and existing_iam references must reach the consumers."
  }
}

# Every caller-supplied input comes from a resource that the caller creates in the
# same apply. The role lookups must still read at plan time, which leaves these
# outputs known. scripts/check-external-mode-plan also fails on any module.iam data
# source that this plan reads during apply.
run "reads_external_roles_at_plan_with_caller_created_inputs" {
  command = plan

  module { source = "./tests/fixtures/external-iam-caller-created-inputs" }

  providers = {
    aws    = aws
    http   = http
    random = random
  }

  assert {
    condition     = module.dataplane.quarantine_function_role_arn == "arn:aws:iam::123456789012:role/mock"
    error_message = "The external role lookups must read at plan time when the caller creates the module's inputs in the same apply."
  }
}

# Rejections. Each one names the input that the message tells the caller to change.

run "rejects_external_eks_in_external_mode" {
  command = plan

  variables {
    use_deployment_mode_external_eks = true
  }

  expect_failures = [var.create_iam]
}

run "rejects_loop_runtime_in_external_mode" {
  command = plan

  # Pins Loop to its v7 Lambda sandboxes, so Sandbox Service, which needs its own
  # subnets and lookups, stays out of this plan and only the external mode
  # rejection fails.
  variables {
    enable_loop_runtime         = true
    create_sandbox_service      = false
    enable_sandbox_service      = false
    create_loop_runtime_microvm = true
  }

  expect_failures = [var.create_iam]
}

run "rejects_remote_support_logs_in_external_mode" {
  command = plan

  variables {
    enable_braintrust_support_logs_access = true
  }

  expect_failures = [var.create_iam]
}

run "rejects_bastion_in_external_mode" {
  command = plan

  variables {
    enable_braintrust_support_shell_access = true
  }

  expect_failures = [var.create_iam]
}

run "rejects_flow_logs_in_external_mode" {
  command = plan

  variables {
    main_vpc_flow_log = {
      enabled          = true
      destination_type = "cloud-watch-logs"
    }
  }

  expect_failures = [terraform_data.external_iam_requirements]
}

run "rejects_brainstore_burst_readers_in_external_mode" {
  command = plan

  variables {
    enable_brainstore_burst_readers = true
  }

  expect_failures = [terraform_data.external_iam_requirements]
}

run "rejects_brainstore_dedicated_compute_in_external_mode" {
  command = plan

  variables {
    enable_brainstore_dedicated_compute = true
  }

  expect_failures = [terraform_data.external_iam_requirements]
}

run "rejects_managed_main_vpc_in_external_mode" {
  command = plan

  variables {
    create_vpc = true
  }

  expect_failures = [terraform_data.external_iam_requirements]
}

run "rejects_managed_quarantine_vpc_in_external_mode" {
  command = plan

  variables {
    existing_quarantine_vpc_id = null
  }

  # existing_quarantine_vpc_id is a hashed input, so every lookup carries the hash for
  # it. The check is a precondition now, so the plan reaches the lookups' hash check.
  override_data {
    target = module.iam.data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "ae1760146bbb5598004751328ca9fc173974297ea4c50fb103ed79de3aabc95e"
      }
    }
  }

  expect_failures = [terraform_data.external_iam_requirements]
}

run "rejects_public_quarantine_privatelink_in_external_mode" {
  command = plan

  variables {
    use_private_gateway_quarantine_proxy = true
  }

  expect_failures = [var.create_iam]
}

run "rejects_private_quarantine_api_access_in_external_mode" {
  command = plan

  variables {
    enable_private_dataplane           = true
    create_quarantine_api_access       = true
    braintrust_api_alb_custom_domain   = "api.example.internal"
    braintrust_api_alb_certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/11111111-1111-1111-1111-111111111111"
  }

  expect_failures = [var.create_iam]
}

run "rejects_api_trust_override_in_external_mode" {
  command = plan

  variables {
    override_api_iam_role_trust_policy = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
  }

  expect_failures = [var.create_iam]
}

run "rejects_brainstore_trust_override_in_external_mode" {
  command = plan

  variables {
    override_brainstore_iam_role_trust_policy = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
  }

  expect_failures = [var.create_iam]
}

run "rejects_permissions_boundary_in_external_mode" {
  command = plan

  variables {
    permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary"
  }

  expect_failures = [var.create_iam]
}

run "rejects_additional_service_policies_in_external_mode" {
  command = plan

  variables {
    service_additional_policy_arns = ["arn:aws:iam::123456789012:policy/extra"]
  }

  expect_failures = [var.create_iam]
}

run "rejects_additional_brainstore_policies_in_external_mode" {
  command = plan

  variables {
    brainstore_additional_policy_arns = ["arn:aws:iam::123456789012:policy/extra"]
  }

  expect_failures = [var.create_iam]
}

run "rejects_assume_role_arn_lists_in_external_mode" {
  command = plan

  variables {
    s3_export_assume_role_arns = ["arn:aws:iam::123456789012:role/export"]
  }

  expect_failures = [var.create_iam]
}

run "rejects_bedrock_assume_role_arns_in_external_mode" {
  command = plan

  variables {
    ai_gateway_bedrock_assume_role_arns = ["arn:aws:iam::123456789012:role/bedrock"]
  }

  expect_failures = [var.create_iam]
}

run "rejects_eks_trust_flags_in_external_mode" {
  command = plan

  variables {
    enable_eks_pod_identity = true
  }

  expect_failures = [var.create_iam]
}

run "rejects_eks_irsa_in_external_mode" {
  command = plan

  variables {
    enable_eks_irsa = true
  }

  expect_failures = [var.create_iam]
}

run "rejects_eks_cluster_arn_and_namespace_in_external_mode" {
  command = plan

  variables {
    existing_eks_cluster_arn = "arn:aws:eks:us-east-1:123456789012:cluster/example"
    eks_namespace            = "braintrust"
  }

  expect_failures = [var.create_iam]
}

# Ownership tag. A module-managed stack tags its IAM with braintrust, and a stack
# that skipped v7.3.0 has no tag at all. Either one would plan to destroy that IAM.
# These runs plan the module directly, because expect_failures can't name a
# lookup inside a child module.

run "rejects_role_tagged_braintrust" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/bt-test-APIHandlerRole"
      path = "/"
      tags = { BraintrustIAMOwner = "braintrust" }
    }
  }

  expect_failures = [data.aws_iam_role.external["api_handler"]]
}

run "rejects_role_without_ownership_tag" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/bt-test-APIHandlerRole"
      path = "/"
      tags = {}
    }
  }

  expect_failures = [data.aws_iam_role.external["api_handler"]]
}

run "rejects_role_with_unexpected_ownership_tag_value" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_role.external["db_monitoring"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/bt-test-db-monitoring"
      path = "/"
      tags = { BraintrustIAMOwner = "someone-else" }
    }
  }

  expect_failures = [data.aws_iam_role.external["db_monitoring"]]
}

run "rejects_existing_iam_arn_for_a_braintrust_tagged_role" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
    existing_iam = {
      "role.gateway_task" = { arn = "arn:aws:iam::123456789012:role/bt-test-gateway-task" }
    }
  }

  override_data {
    target = data.aws_iam_role.external["gateway_task"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/bt-test-gateway-task"
      path = "/"
      tags = { BraintrustIAMOwner = "braintrust" }
    }
  }

  expect_failures = [data.aws_iam_role.external["gateway_task"]]
}

run "rejects_instance_profile_without_a_role" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_instance_profile.external[0]
    values = {
      arn      = "arn:aws:iam::123456789012:instance-profile/bt-test-brainstore-instance-profile"
      path     = "/"
      role_arn = ""
    }
  }

  expect_failures = [data.aws_iam_instance_profile.external[0]]
}

run "rejects_instance_profile_whose_role_is_not_the_brainstore_role" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_instance_profile.external[0]
    values = {
      arn      = "arn:aws:iam::123456789012:instance-profile/bt-test-brainstore-instance-profile"
      path     = "/"
      role_arn = "arn:aws:iam::123456789012:role/bt-test-other-role"
    }
  }

  expect_failures = [data.aws_iam_instance_profile.external[0]]
}

# Input-match tags. A customer-tagged role must carry the region and the inputs hash
# that this stack computes, so a standalone call that disagrees with the stack fails
# the plan. The checks sit on the external_role_checks output, which nothing reads,
# so the failure is the output's and not a lookup's. A mocked run can't tell the
# region check from the hash check, and it can't read the messages, which name each
# role and print the expected value. The hash and tags here are for this file's
# inputs.

run "rejects_role_created_for_another_region" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-west-2"
        BraintrustIAMConfigHash       = "c62048025f794f31ed053358d14e745b3d0f6b5adc77c3547e36b742be741d59"
      }
    }
  }

  expect_failures = [output.external_role_checks]
}

run "rejects_role_with_different_inputs_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "0000000000000000000000000000000000000000000000000000000000000000"
      }
    }
  }

  expect_failures = [output.external_role_checks]
}

run "rejects_customer_role_without_input_tags" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  # Security's roles from before these tags existed, or from other tooling.
  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner = "customer"
      }
    }
  }

  expect_failures = [output.external_role_checks]
}

# A braintrust-tagged role fails only the ownership postcondition on its lookup, with
# its own message. Its region and hash tags, right or wrong, add no second failure.
run "reports_only_ownership_failure_for_braintrust_role" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "braintrust"
        BraintrustIAMDeploymentRegion = "us-west-2"
        BraintrustIAMConfigHash       = "0000000000000000000000000000000000000000000000000000000000000000"
      }
    }
  }

  expect_failures = [data.aws_iam_role.external["api_handler"]]
}

# The standalone call in MIGRATION_V8.md sets every shared feature gate, and the
# external IAM example sets the same values. Both hash like a root external call on
# the root defaults with the same supplied VPC, which is the hash that this file's
# lookups carry.
run "hashes_standalone_example_like_a_root_external_call_on_defaults" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                         = "customer"
    create_iam                        = true
    region                            = "us-east-1"
    account_id                        = "123456789012"
    enable_quarantine_vpc             = true
    enable_quarantine_pruner          = false
    enable_brainstore_ec2_ssm         = false
    brainstore_enable_export          = true
    api_ecs_enable_execute_command    = false
    ai_gateway_enable_execute_command = false
    existing_quarantine_vpc_id        = "vpc-87654321"
  }

  assert {
    condition     = aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "c62048025f794f31ed053358d14e745b3d0f6b5adc77c3547e36b742be741d59"
    error_message = "A standalone call with every gate set to the root default must hash like a root external call on its defaults."
  }
}

# The region and input-hash checks sit on an output that nothing reads, not on the
# lookups. A condition on a lookup would make its read depend on every input it
# checks, and Terraform defers a read whose dependencies have a pending change. Then
# every role ARN would be unknown, and an unrelated change to a resource behind a
# hashed input would replace task definitions and launch templates and republish
# Lambdas. The fixture owns a resource that feeds custom_ca_bundle_secret_arn and
# calls the root module in external mode. The second run replaces only that
# resource, so the secret ARN is unknown while the plan runs, and the role ARNs
# that the lookups return must stay known. The fixture can't feed
# existing_quarantine_vpc_id instead, because the root's count on the managed
# quarantine VPC needs it at plan time. scripts/check-iam-dependencies checks the same
# thing on the graph.

run "applies_an_external_stack_with_a_caller_owned_quarantine_vpc" {
  command = apply
  module { source = "./tests/fixtures/external-iam-upstream-change" }
  providers = {
    aws    = aws
    http   = http
    random = random
  }

  # The CA secret is a hashed input, so every lookup carries the hash for it.
  override_data {
    target = module.dataplane.module.iam.data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "6998f54a51dfa925acfc52a1aa14b22cf4649785817ef9da5ab7aa783beaaf6e"
      }
    }
  }

  override_data {
    target = module.dataplane.module.kms[0].data.aws_iam_role.autoscaling_service_linked_role
    values = { arn = "arn:aws:iam::123456789012:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling" }
  }
}

run "keeps_role_lookups_known_after_unrelated_upstream_change" {
  command = plan
  module { source = "./tests/fixtures/external-iam-upstream-change" }
  providers = {
    aws    = aws
    http   = http
    random = random
  }

  variables {
    revision = "second"
  }

  # The CA secret is a hashed input, so every lookup carries the hash for it.
  override_data {
    target = module.dataplane.module.iam.data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "6998f54a51dfa925acfc52a1aa14b22cf4649785817ef9da5ab7aa783beaaf6e"
      }
    }
  }

  override_data {
    target = module.dataplane.module.kms[0].data.aws_iam_role.autoscaling_service_linked_role
    values = { arn = "arn:aws:iam::123456789012:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling" }
  }

  # Comparing with the baseline fails, with an error and not a mismatch, when
  # either ARN is unknown.
  assert {
    condition = (
      output.quarantine_function_role_arn == run.applies_an_external_stack_with_a_caller_owned_quarantine_vpc.quarantine_function_role_arn
    )
    error_message = "An unrelated change upstream of a hashed input must leave the role lookups, and so every role ARN, known at plan time."
  }
}

# Ownership marker. A stack that has applied once can't change create_iam in either
# direction. A flip would otherwise plan to destroy every role the stack created, or
# try to create roles that security already owns. Each flip applies a stack and plans
# the other mode against the same state. The fixture is external-compatible, with
# supplied VPCs, no rejected feature, empty name maps and customer-tagged lookups,
# so the marker's postcondition is the only failure.

run "applies_a_managed_stack_with_the_ownership_marker" {
  command   = apply
  state_key = "marked_managed"

  variables {
    create_iam = true
  }

  assert {
    condition     = terraform_data.iam_ownership_mode.output == true && length(module.customer_iam) == 0
    error_message = "A managed stack must record create_iam = true without looking up customer IAM."
  }
}

run "validates_customer_iam_with_supplied_networks" {
  command   = plan
  state_key = "marked_managed"

  variables {
    create_iam          = true
    iam_migration_phase = "validate"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }

  assert {
    condition = (
      module.customer_iam[0].role_names.api_handler == "security-api"
      && module.customer_iam[0].policy_inputs.existing_quarantine_vpc_id == "vpc-87654321"
      && module.iam.instance_profile_names.brainstore == "bt-test-brainstore-instance-profile"
    )
    error_message = "Validation must use the supplied quarantine VPC and keep the managed profile unchanged."
  }
}

run "validates_the_same_iam_inputs_for_an_existing_database" {
  command = plan

  variables {
    create_iam          = true
    iam_migration_phase = "validate"
    create_database     = false
    existing_postgres_connection = {
      host                    = "database.example.internal"
      credentials_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
      credentials_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    }
  }

  override_data {
    target = module.customer_iam[0].data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "d337a1f03bb8f72b07db49afb4a929e98c06f88264350c4b115d232dd63a338f"
      }
    }
  }

  assert {
    condition     = module.customer_iam[0].policy_inputs == module.iam.policy_inputs
    error_message = "Migration must validate the same database secret and encryption key used at retirement."
  }
}

run "rejects_retirement_before_cutover" {
  command   = plan
  state_key = "marked_managed"

  variables {
    iam_migration_phase = "retired"
  }

  expect_failures = [terraform_data.iam_cutover]
}

# scripts/check-external-mode-plan checks the consumers and policy writers
# in both directions. Keep the same application bundle throughout.
run "plans_customer_iam_cutover" {
  command   = plan
  state_key = "marked_managed"

  variables {
    create_iam          = true
    iam_migration_phase = "cutover"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }

  assert {
    condition = (
      terraform_data.iam_ownership_mode.output
      && output.quarantine_function_role_arn == module.customer_iam[0].quarantine_function_role_arn
      && output.quarantine_function_role_arn != module.iam.quarantine_function_role_arn
    )
    error_message = "Cutover must expose the customer runner role and retain managed ownership."
  }
}

run "applies_customer_iam_cutover" {
  command   = apply
  state_key = "marked_managed"

  variables {
    create_iam          = true
    iam_migration_phase = "cutover"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }
}

run "repeats_customer_iam_cutover" {
  command   = plan
  state_key = "marked_managed"

  variables {
    create_iam          = true
    iam_migration_phase = "cutover"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }
}

# This plan deliberately still has the source bindings. Never apply it.
# The plan checker requires only the exact standalone deletions here.
run "shows_remaining_bindings_before_handoff" {
  command   = plan
  state_key = "marked_managed"

  variables {
    create_iam          = true
    iam_migration_phase = "handoff"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }
}

# A separate mock state models the source after standalone bindings have
# been removed. Never apply the preceding plan to produce this state.
run "models_source_after_policy_removal" {
  command   = apply
  state_key = "handed_off"

  variables {
    create_iam          = true
    iam_migration_phase = "handoff"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }
}

run "keeps_source_clean_after_policy_removal" {
  command   = plan
  state_key = "handed_off"

  variables {
    create_iam          = true
    iam_migration_phase = "handoff"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }
}

run "restores_managed_roles_without_reclaiming_policies" {
  command   = plan
  state_key = "handed_off"

  variables {
    create_iam          = true
    iam_migration_phase = "handoff_rollback"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }

  assert {
    condition     = output.quarantine_function_role_arn == module.iam.quarantine_function_role_arn && terraform_data.iam_ownership_mode.output
    error_message = "Rollback after handoff must restore the managed role and preserve the ownership marker."
  }
}

run "plans_retirement_after_handoff" {
  command   = plan
  state_key = "handed_off"

  variables {
    iam_migration_phase = "retired"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }

  assert {
    condition = (
      terraform_data.iam_ownership_mode.output && terraform_data.iam_cutover[0].output
      && length(module.customer_iam) == 0 && module.iam.api_handler_role_arn == "arn:aws:iam::123456789012:role/mock"
      && output.quarantine_function_role_arn == module.iam.quarantine_function_role_arn
    )
    error_message = "Retirement must preserve the managed origin and resolve customer identities through module.iam."
  }
}

run "retires_managed_roles" {
  command   = apply
  state_key = "handed_off"

  variables {
    iam_migration_phase = "retired"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }
}

run "keeps_retired_stack_clean" {
  command   = plan
  state_key = "handed_off"

  variables {
    iam_migration_phase = "retired"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }
}

run "rejects_removing_retired_phase" {
  command         = plan
  state_key       = "handed_off"
  expect_failures = [terraform_data.iam_ownership_mode, terraform_data.external_iam_requirements]
}

# Removing both settings also removes the count-gated records. Terraform
# skips their postconditions on delete, so the pipeline must reject this
# saved plan. scripts/check-external-mode-plan exercises that check.
run "plans_unsupported_managed_reversal_for_pipeline_check" {
  command   = plan
  state_key = "handed_off"

  variables {
    create_iam = true
  }
}

run "models_handoff_with_managed_networks" {
  command   = apply
  state_key = "managed_networks"

  variables {
    create_iam                 = true
    iam_migration_phase        = "handoff"
    create_vpc                 = true
    existing_quarantine_vpc_id = null
    override_iam_names         = { "role.api_handler" = { name = "security-api" } }
    existing_iam               = { "instance_profile.brainstore" = { name = "security-profile" } }
  }

  override_resource {
    target = module.quarantine_vpc[0].aws_vpc.vpc
    values = { id = "vpc-87654321" }
  }
}

run "plans_retirement_with_managed_networks" {
  command   = plan
  state_key = "managed_networks"

  variables {
    iam_migration_phase        = "retired"
    create_vpc                 = true
    existing_quarantine_vpc_id = null
    override_iam_names         = { "role.api_handler" = { name = "security-api" } }
    existing_iam               = { "instance_profile.brainstore" = { name = "security-profile" } }
  }

  assert {
    condition     = module.iam.policy_inputs.existing_quarantine_vpc_id == "vpc-87654321"
    error_message = "The permanent lookup must use the existing managed quarantine VPC for the customer IAM hash."
  }
}

run "restores_managed_consumers_on_validate" {
  command   = plan
  state_key = "marked_managed"

  variables {
    create_iam          = true
    iam_migration_phase = "validate"
    override_iam_names  = { "role.api_handler" = { name = "security-api" } }
    existing_iam        = { "instance_profile.brainstore" = { name = "security-profile" } }
  }

  assert {
    condition     = output.quarantine_function_role_arn == module.iam.quarantine_function_role_arn
    error_message = "Returning to validate must restore the managed runner role."
  }
}

run "rejects_iam_validation_with_remote_support" {
  command = plan

  variables {
    create_iam                            = true
    iam_migration_phase                   = "validate"
    enable_braintrust_support_logs_access = true
  }

  expect_failures = [terraform_data.iam_ownership_mode]
}

run "rejects_migration_validation_in_external_mode" {
  command = plan

  variables {
    iam_migration_phase = "validate"
  }

  expect_failures = [var.iam_migration_phase]
}

run "rejects_unknown_iam_migration_phase" {
  command = plan

  variables {
    create_iam          = true
    iam_migration_phase = "unknown"
  }

  expect_failures = [var.iam_migration_phase]
}

run "rejects_flip_to_external_on_marked_stack" {
  command   = plan
  state_key = "marked_managed"

  expect_failures = [terraform_data.iam_ownership_mode]
}

run "applies_an_external_stack_with_the_ownership_marker" {
  command   = apply
  state_key = "marked_external"

  assert {
    condition     = terraform_data.iam_ownership_mode.output == false
    error_message = "An external stack must record create_iam = false in the ownership marker."
  }
}

run "rejects_flip_to_managed_on_marked_stack" {
  command   = plan
  state_key = "marked_external"

  variables {
    create_iam = true
  }

  expect_failures = [terraform_data.iam_ownership_mode]
}
