# The inputs that choose who owns IAM and which identities the module uses:
# iam_owner, create_iam, override_iam_names, existing_iam, region and
# account_id. Most runs plan modules/iam directly, because a root plan can't see
# its variable validations or lookups. The last two plan the root module.
#
# With create_iam = false the module looks roles up. The mock returns a role that
# security created, with the customer owner tag and the region and input-hash tags
# that security's standalone call sets. The hash is the one for modules/iam at its
# defaults, {"deployment_name":"bt-test"}. A run that sets another hashed input
# overrides every lookup with its own hash, and a run that needs a different ARN,
# path or tag overrides one lookup. The ownership-tag cases are in
# iam_external_mode.tftest.hcl.

mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_role" {
    defaults = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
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
  deployment_name = "bt-test"
  region          = "us-east-1"
  account_id      = "123456789012"
}

run "plans_standalone_call_without_created_resources" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                  = "customer"
    enable_quarantine_vpc      = true
    enable_quarantine_pruner   = true
    existing_quarantine_vpc_id = "vpc-0123456789abcdef0"
    brainstore_asg_names       = []
  }

  assert {
    condition = (
      length(aws_iam_role.api_handler) == 1
      && length(aws_iam_role.api_ecs_task_execution) == 1
      && length(aws_iam_role.gateway_task_execution) == 1
      && length(aws_iam_role.gateway_task) == 1
      && length(aws_iam_role.brainstore) == 1
      && length(aws_iam_role.brainstore_deployment_waiter) == 1
      && length(aws_iam_role.db_monitoring) == 1
      && length(aws_iam_role.quarantine_function) == 1
      && length(aws_iam_role.automation_cron) == 1
      && length(aws_iam_role.billing_cron) == 1
      && length(aws_iam_role.catchup_etl) == 1
      && length(aws_iam_role.migrate_database) == 1
      && length(aws_iam_role.quarantine_pruner) == 1
      && length(aws_iam_role.quarantine_warmup) == 1
      && length(aws_iam_role.automation_cron_schedule) == 1
      && length(aws_iam_role.billing_cron_schedule) == 1
      && length(aws_iam_role.catchup_etl_schedule) == 1
      && length(aws_iam_role.quarantine_pruner_schedule) == 1
      && length(aws_iam_instance_profile.brainstore) == 1
    )
    error_message = "A standalone run must plan every role that external mode looks up, without created_resources."
  }
}

run "tags_standalone_resources_with_customer_owner" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                  = "customer"
    enable_quarantine_vpc      = true
    enable_quarantine_pruner   = true
    existing_quarantine_vpc_id = "vpc-0123456789abcdef0"
    custom_tags                = { Environment = "test" }
  }

  assert {
    condition = alltrue([
      for tags in [
        aws_iam_role.db_monitoring[0].tags,
        aws_iam_role.brainstore_deployment_waiter[0].tags,
        aws_iam_role.api_ecs_task_execution[0].tags,
        aws_iam_role.gateway_task_execution[0].tags,
        aws_iam_role.gateway_task[0].tags,
        aws_iam_role.api_handler[0].tags,
        aws_iam_role.brainstore[0].tags,
        aws_iam_role.quarantine_function[0].tags,
        aws_iam_policy.api_handler[0].tags,
        aws_iam_policy.api_handler_quarantine[0].tags,
        aws_iam_instance_profile.brainstore[0].tags,
        aws_iam_role.automation_cron[0].tags,
        aws_iam_role.billing_cron[0].tags,
        aws_iam_role.catchup_etl[0].tags,
        aws_iam_role.migrate_database[0].tags,
        aws_iam_role.quarantine_pruner[0].tags,
        aws_iam_role.quarantine_warmup[0].tags,
        aws_iam_role.automation_cron_schedule[0].tags,
        aws_iam_role.billing_cron_schedule[0].tags,
        aws_iam_role.catchup_etl_schedule[0].tags,
        aws_iam_role.quarantine_pruner_schedule[0].tags,
      ] : tags.BraintrustIAMOwner == "customer" && tags.Environment == "test"
    ])
    error_message = "Every role, managed policy and instance profile in a standalone run must carry BraintrustIAMOwner = customer, and keep the caller's other tags."
  }
}

run "skips_the_default_role_in_standalone_call" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "customer"
  }

  assert {
    condition = (
      length(aws_iam_role.default) == 0
      && length(aws_iam_role_policy_attachment.default_vpc_access) == 0
      && length(aws_iam_role_policy.default) == 0
    )
    error_message = "A standalone run must not create the default role."
  }
}

run "keeps_default_role_in_the_managed_call" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    created_resources = {
      kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
      database_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseSecret-AbCdEf"
      database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseUrl-AbCdEf"
      function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/FunctionToolsSecret-AbCdEf"
      redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/RedisUrl-AbCdEf"
      brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/brainstore/license-key-AbCdEf"
      brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore-1"
      code_bundle_s3_bucket_arn         = "arn:aws:s3:::bt-test-code-bundles-1"
      lambda_responses_s3_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses-1"
    }
    brainstore_deployment_log_group_arn = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
    brainstore_asg_names                = ["bt-test-brainstore-reader-123"]
  }

  assert {
    condition     = length(aws_iam_role.default) == 1 && length(aws_iam_role_policy.default) == 1 && aws_iam_role.default[0].tags.BraintrustIAMOwner == "braintrust"
    error_message = "The managed call must keep the default role with the braintrust owner tag."
  }
}

run "rejects_unknown_iam_owner" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "security"
  }

  expect_failures = [var.iam_owner]
}

run "rejects_customer_owner_without_create_iam" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner  = "customer"
    create_iam = false
  }

  expect_failures = [var.iam_owner]
}

run "rejects_region_that_differs_from_the_provider" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "customer"
    region    = "eu-west-1"
  }

  expect_failures = [data.aws_region.current]
}

run "rejects_account_that_differs_from_the_provider" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner  = "customer"
    account_id = "999999999999"
  }

  expect_failures = [data.aws_caller_identity.current]
}

run "resolves_default_names_when_both_maps_are_empty" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam                 = false
    enable_quarantine_vpc      = true
    enable_quarantine_pruner   = true
    brainstore_asg_names       = []
    existing_quarantine_vpc_id = "vpc-0123456789abcdef0"
  }

  # This run sets hashed inputs, so every lookup carries the hash for them.
  override_data {
    target = data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "ed2b6267a8c5217bce7de1e7db6439011e24b9b1dff7504d97fec2d154c08f23"
      }
    }
  }

  assert {
    condition = toset(keys(data.aws_iam_role.external)) == toset([
      "api_handler", "api_ecs_task_execution", "brainstore", "quarantine_function",
      "gateway_task_execution", "gateway_task", "db_monitoring", "brainstore_deployment_waiter",
      "automation_cron", "billing_cron", "catchup_etl", "migrate_database", "quarantine_pruner", "quarantine_warmup",
      "automation_cron_schedule", "billing_cron_schedule", "catchup_etl_schedule", "quarantine_pruner_schedule",
    ])
    error_message = "External mode must look up every role that the enabled features need, and neither the default nor the AIProxy invoke role."
  }

  assert {
    condition = (
      data.aws_iam_role.external["api_handler"].name == "bt-test-APIHandlerRole"
      && data.aws_iam_role.external["db_monitoring"].name == "bt-test-db-monitoring"
      && data.aws_iam_role.external["quarantine_pruner_schedule"].name == "bt-test-QuarantinePrunerScheduleRole"
      && data.aws_iam_instance_profile.external[0].name == "bt-test-brainstore-instance-profile"
    )
    error_message = "Each lookup must read the default name that security's standalone run creates."
  }

  assert {
    condition     = length(aws_iam_role.api_handler) == 0 && length(aws_iam_instance_profile.brainstore) == 0
    error_message = "External mode must create no IAM."
  }
}

run "looks_up_only_the_roles_that_the_enabled_features_need" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
  }

  assert {
    condition     = !contains(keys(data.aws_iam_role.external), "quarantine_function") && !contains(keys(data.aws_iam_role.external), "quarantine_pruner_schedule")
    error_message = "A role whose feature is off must not be looked up."
  }
}

run "applies_sparse_name_and_path_overrides_to_lookups" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
    override_iam_names = {
      "role.api_handler"            = { name = "example-api", path = "/security/" }
      "instance_profile.brainstore" = { name = "example-brainstore-profile" }
      "policy.api_handler"          = { name = "example-api-policy" }
    }
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/security/example-api"
      path = "/security/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  assert {
    condition = (
      data.aws_iam_role.external["api_handler"].name == "example-api"
      && data.aws_iam_role.external["brainstore"].name == "bt-test-brainstore-ec2-role"
      && data.aws_iam_instance_profile.external[0].name == "example-brainstore-profile"
      && output.role_names.api_handler == "example-api"
      && output.api_handler_role_arn == "arn:aws:iam::123456789012:role/security/example-api"
    )
    error_message = "An override must change only the fields it lists, and the other roles must keep their default names."
  }
}

run "applies_name_and_path_overrides_to_standalone_roles" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "customer"
    override_iam_names = {
      "role.api_handler"            = { name = "example-api", path = "/security/" }
      "instance_profile.brainstore" = { path = "/security/" }
    }
  }

  assert {
    condition = (
      aws_iam_role.api_handler[0].name == "example-api"
      && aws_iam_role.api_handler[0].path == "/security/"
      && aws_iam_role.brainstore[0].name == "bt-test-brainstore-ec2-role"
      && aws_iam_instance_profile.brainstore[0].name == "bt-test-brainstore-instance-profile"
      && aws_iam_instance_profile.brainstore[0].path == "/security/"
    )
    error_message = "The names and paths that security creates must match the ones that infrastructure looks up."
  }
}

run "names_customer_policies_without_changing_the_config_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                  = "customer"
    enable_quarantine_vpc      = true
    enable_quarantine_pruner   = true
    existing_quarantine_vpc_id = "vpc-0123456789abcdef0"
    override_iam_names = {
      "role.api_handler"              = { name = "example-api" }
      "policy.api_handler"            = { name = "example-api-policy" }
      "policy.api_handler_quarantine" = { name = "example-quarantine-policy" }
    }
  }

  # Give each policy a distinct ARN at plan time so a swapped attachment fails.
  override_resource {
    target          = aws_iam_policy.api_handler[0]
    override_during = plan
    values          = { arn = "arn:aws:iam::123456789012:policy/example-api-policy" }
  }

  override_resource {
    target          = aws_iam_policy.api_handler_quarantine[0]
    override_during = plan
    values          = { arn = "arn:aws:iam::123456789012:policy/example-quarantine-policy" }
  }

  assert {
    condition = (
      aws_iam_policy.api_handler[0].name == "example-api-policy"
      && aws_iam_policy.api_handler_quarantine[0].name == "example-quarantine-policy"
      && jsonencode(output.policy_inputs) == jsonencode(run.plans_standalone_call_without_created_resources.policy_inputs)
    )
    error_message = "Standalone policy names must change independently of the inputs used for the IAM configuration hash."
  }

  assert {
    condition = (
      aws_iam_role_policy_attachment.api_handler[0].role == "example-api"
      && aws_iam_role_policy_attachment.api_handler[0].policy_arn == aws_iam_policy.api_handler[0].arn
      && aws_iam_role_policy_attachment.api_handler_quarantine[0].role == "example-api"
      && aws_iam_role_policy_attachment.api_handler_quarantine[0].policy_arn == aws_iam_policy.api_handler_quarantine[0].arn
    )
    error_message = "Both customer policies must attach to the customer API role using their respective ARNs."
  }
}

run "skips_the_quarantine_policy_and_attachment_when_quarantine_is_disabled" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner             = "customer"
    enable_quarantine_vpc = false
    override_iam_names = {
      "policy.api_handler"            = { name = "example-api-policy" }
      "policy.api_handler_quarantine" = { name = "example-api-policy" }
    }
  }

  # The unused name cannot collide with the only policy being created.
  assert {
    condition = (
      aws_iam_policy.api_handler[0].name == "example-api-policy"
      && length(aws_iam_role_policy_attachment.api_handler) == 1
      && length(aws_iam_policy.api_handler_quarantine) == 0
      && length(aws_iam_role_policy_attachment.api_handler_quarantine) == 0
    )
    error_message = "With quarantine disabled, only the API policy and its attachment should exist."
  }
}

run "rejects_policy_paths" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner          = "customer"
    override_iam_names = { "policy.api_handler" = { name = "example-api", path = "/security/" } }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_a_policy_name_that_collides_with_the_quarantine_default" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                  = "customer"
    enable_quarantine_vpc      = true
    existing_quarantine_vpc_id = "vpc-0123456789abcdef0"
    override_iam_names         = { "policy.api_handler" = { name = "bt-test-apihandlerquarantinepolicy" } }
  }

  expect_failures = [data.aws_caller_identity.current]
}

run "leaves_role_paths_unset_without_an_override" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "customer"
  }

  # A set path would force a replacement on a state that never wrote it.
  assert {
    condition     = output.role_names.api_handler == "bt-test-APIHandlerRole" && aws_iam_role.api_handler[0].path == null
    error_message = "A role without a path override must leave path unset, so existing managed roles don't change."
  }
}

run "reads_existing_iam_references_back" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
    existing_iam = {
      "role.gateway_task"           = { arn = "arn:aws:iam::123456789012:role/security/example-gateway" }
      "instance_profile.brainstore" = { arn = "arn:aws:iam::123456789012:instance-profile/example-profile" }
    }
  }

  override_data {
    target = data.aws_iam_role.external["gateway_task"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/security/example-gateway"
      path = "/security/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  override_data {
    target = data.aws_iam_instance_profile.external[0]
    values = {
      arn      = "arn:aws:iam::123456789012:instance-profile/example-profile"
      path     = "/"
      role_arn = "arn:aws:iam::123456789012:role/mock"
    }
  }

  assert {
    condition = (
      data.aws_iam_role.external["gateway_task"].name == "example-gateway"
      && data.aws_iam_instance_profile.external[0].name == "example-profile"
      && output.gateway_task_role_arn == "arn:aws:iam::123456789012:role/security/example-gateway"
    )
    error_message = "A role or instance profile supplied by ARN must be looked up by the name in that ARN."
  }
}

run "rejects_existing_iam_arn_that_the_lookup_doesnt_return" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
    existing_iam = {
      "role.gateway_task" = { arn = "arn:aws:iam::123456789012:role/security/example-gateway" }
    }
  }

  override_data {
    target = data.aws_iam_role.external["gateway_task"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/other/example-gateway"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  expect_failures = [data.aws_iam_role.external["gateway_task"]]
}

run "rejects_role_in_another_account" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::999999999999:role/bt-test-APIHandlerRole"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  expect_failures = [data.aws_iam_role.external["api_handler"]]
}

run "rejects_role_in_another_partition" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws-cn:iam::123456789012:role/bt-test-APIHandlerRole"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  expect_failures = [data.aws_iam_role.external["api_handler"]]
}

run "rejects_role_with_a_path_that_differs_from_the_expected_one" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/bt-test-APIHandlerRole"
      path = "/other/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  expect_failures = [data.aws_iam_role.external["api_handler"]]
}

run "rejects_roles_that_resolve_to_the_same_name" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
    override_iam_names = {
      "role.billing_cron_schedule" = { name = "bt-test-AutomationCronScheduleRole" }
    }
  }

  expect_failures = [data.aws_caller_identity.current]
}

run "rejects_case_insensitive_name_collision" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "customer"
    override_iam_names = {
      "role.billing_cron" = { name = "BT-TEST-AUTOMATIONCRONROLE" }
    }
  }

  expect_failures = [data.aws_caller_identity.current]
}

run "rejects_case_insensitive_name_collision_in_external_mode" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
    override_iam_names = {
      "role.billing_cron" = { name = "BT-TEST-AUTOMATIONCRONROLE" }
    }
  }

  expect_failures = [data.aws_caller_identity.current]
}

run "rejects_scheduler_roles_that_share_an_existing_iam_arn" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
    existing_iam = {
      "role.automation_cron_schedule" = { arn = "arn:aws:iam::123456789012:role/shared-schedule" }
      "role.billing_cron_schedule"    = { arn = "arn:aws:iam::123456789012:role/shared-schedule" }
    }
  }

  override_data {
    target = data.aws_iam_role.external["automation_cron_schedule"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/shared-schedule"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  override_data {
    target = data.aws_iam_role.external["billing_cron_schedule"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/shared-schedule"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  expect_failures = [data.aws_caller_identity.current]
}

run "rejects_unknown_override_key" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handlr" = { name = "typo" } }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_override_of_the_default_role" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner          = "customer"
    override_iam_names = { "role.default" = { name = "example-default" } }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_unknown_override_field" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handler" = { arn = "arn:aws:iam::123456789012:role/x" } }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_empty_override_name" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handler" = { name = "" } }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_role_name_longer_than_64_characters" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handler" = { name = "a2345678901234567890123456789012345678901234567890123456789012345" } }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_override_path_without_slashes" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handler" = { path = "security" } }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_unknown_existing_iam_key" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam   = false
    existing_iam = { "role.not_a_role" = { arn = "arn:aws:iam::123456789012:role/x" } }
  }

  expect_failures = [var.existing_iam]
}

run "rejects_unknown_existing_iam_field" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam   = false
    existing_iam = { "role.api_handler" = { name = "bt-test-APIHandlerRole" } }
  }

  expect_failures = [var.existing_iam]
}

run "rejects_existing_iam_arn_that_is_not_a_role_arn" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam   = false
    existing_iam = { "role.api_handler" = { arn = "arn:aws:iam::123456789012:instance-profile/x" } }
  }

  expect_failures = [var.existing_iam]
}

run "rejects_override_name_that_contradicts_the_existing_iam_arn" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handler" = { name = "example-api" } }
    existing_iam       = { "role.api_handler" = { arn = "arn:aws:iam::123456789012:role/other-name" } }
  }

  expect_failures = [var.existing_iam]
}

run "rejects_override_path_that_conflicts_with_existing_iam" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handler" = { path = "/other/" } }
    existing_iam       = { "role.api_handler" = { arn = "arn:aws:iam::123456789012:role/security/bt-test-APIHandlerRole" } }
  }

  expect_failures = [var.existing_iam]
}

run "accepts_override_path_that_matches_existing_iam" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam         = false
    override_iam_names = { "role.api_handler" = { path = "/security/" } }
    existing_iam       = { "role.api_handler" = { arn = "arn:aws:iam::123456789012:role/security/bt-test-APIHandlerRole" } }
  }

  override_data {
    target = data.aws_iam_role.external["api_handler"]
    values = {
      arn  = "arn:aws:iam::123456789012:role/security/bt-test-APIHandlerRole"
      path = "/security/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
      }
    }
  }

  assert {
    condition     = output.api_handler_role_arn == "arn:aws:iam::123456789012:role/security/bt-test-APIHandlerRole"
    error_message = "An override path that agrees with the existing_iam ARN must pass."
  }
}

run "treats_empty_kms_key_arn_as_null" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner   = "customer"
    kms_key_arn = ""
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.brainstore_kms_policy[0].policy).Statement == [{
        Sid       = "AllowUseKMSKeys"
        Effect    = "Allow"
        Action    = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey"]
        Resource  = ["arn:aws:kms:us-east-1:123456789012:key/*"]
        Condition = { "ForAnyValue:StringEquals" = { "kms:ResourceAliases" = "alias/braintrust/bt-test" } }
      }]
    )
    error_message = "An empty kms_key_arn must render the same alias scope as null, not an empty exact ARN."
  }
}

run "rejects_instance_profile_arn_and_name_that_disagree" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam = false
    existing_iam = {
      "instance_profile.brainstore" = { arn = "arn:aws:iam::123456789012:instance-profile/one", name = "two" }
    }
  }

  expect_failures = [var.existing_iam]
}

run "rejects_existing_iam_when_the_module_creates_iam" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner    = "customer"
    existing_iam = { "role.api_handler" = { arn = "arn:aws:iam::123456789012:role/x" } }
  }

  expect_failures = [var.existing_iam]
}

run "rejects_override_iam_names_when_the_root_creates_iam" {
  command = plan

  variables {
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    override_iam_names     = { "role.api_handler" = { name = "example-api" } }
  }


  override_data {
    target = module.kms[0].data.aws_iam_role.autoscaling_service_linked_role
    values = { arn = "arn:aws:iam::123456789012:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling" }
  }

  expect_failures = [var.override_iam_names]
}

run "rejects_existing_iam_when_the_root_creates_iam" {
  command = plan

  variables {
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    existing_iam           = { "role.api_handler" = { arn = "arn:aws:iam::123456789012:role/x" } }
  }


  override_data {
    target = module.kms[0].data.aws_iam_role.autoscaling_service_linked_role
    values = { arn = "arn:aws:iam::123456789012:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling" }
  }

  expect_failures = [var.existing_iam]
}

# Input-match tags. Security's standalone call tags what it creates with the region
# and a hash of the inputs that shape the policies, and infrastructure's external
# call compares both with the roles it looks up (external_role_checks in
# modules/iam/outputs.tf). The hashes below are computed outside Terraform, from
# the canonical JSON of each input set, so these runs pin the canonicalization too.

run "tags_standalone_roles_with_region_and_inputs_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                   = "customer"
    enable_quarantine_vpc       = true
    enable_quarantine_pruner    = true
    existing_quarantine_vpc_id  = "vpc-0123456789abcdef0"
    custom_ca_bundle_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/ca-bundle-AbCdEf"
    brainstore_enable_export    = true
    # Standalone-only inputs stay out of the hash, and a caller tag can't override the input tags.
    permissions_boundary_arn   = "arn:aws:iam::123456789012:policy/boundary"
    s3_export_assume_role_arns = ["arn:aws:iam::123456789012:role/export"]
    custom_tags = {
      BraintrustIAMDeploymentRegion = "eu-west-1"
      BraintrustIAMConfigHash       = "not-the-hash"
    }
  }

  assert {
    condition = alltrue([
      for tags in [
        aws_iam_role.db_monitoring[0].tags,
        aws_iam_role.brainstore_deployment_waiter[0].tags,
        aws_iam_role.api_ecs_task_execution[0].tags,
        aws_iam_role.gateway_task_execution[0].tags,
        aws_iam_role.gateway_task[0].tags,
        aws_iam_role.api_handler[0].tags,
        aws_iam_role.brainstore[0].tags,
        aws_iam_role.quarantine_function[0].tags,
        aws_iam_policy.api_handler[0].tags,
        aws_iam_policy.api_handler_quarantine[0].tags,
        aws_iam_instance_profile.brainstore[0].tags,
        aws_iam_role.automation_cron[0].tags,
        aws_iam_role.billing_cron[0].tags,
        aws_iam_role.catchup_etl[0].tags,
        aws_iam_role.migrate_database[0].tags,
        aws_iam_role.quarantine_pruner[0].tags,
        aws_iam_role.quarantine_warmup[0].tags,
        aws_iam_role.automation_cron_schedule[0].tags,
        aws_iam_role.billing_cron_schedule[0].tags,
        aws_iam_role.catchup_etl_schedule[0].tags,
        aws_iam_role.quarantine_pruner_schedule[0].tags,
      ] : tags.BraintrustIAMDeploymentRegion == "us-east-1" && tags.BraintrustIAMConfigHash == "e869991537039bffd5557e132cf9cd3278d7e96d56575353a4e078bb61174b2f"
    ])
    error_message = "Every role, managed policy and instance profile in a standalone run must carry the region and the inputs hash, and a caller tag must not override either."
  }
}

run "omits_input_tags_on_managed_call" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    enable_quarantine_vpc = true
    created_resources = {
      kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
      database_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseSecret-AbCdEf"
      database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseUrl-AbCdEf"
      function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/FunctionToolsSecret-AbCdEf"
      redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/RedisUrl-AbCdEf"
      brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/brainstore/license-key-AbCdEf"
      brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore-1"
      code_bundle_s3_bucket_arn         = "arn:aws:s3:::bt-test-code-bundles-1"
      lambda_responses_s3_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses-1"
      quarantine_vpc_id                 = "vpc-87654321"
    }
    brainstore_deployment_log_group_arn = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
    brainstore_asg_names                = ["bt-test-brainstore-reader-123"]
  }

  # The managed call looks nothing up, and tags on every managed role would add an
  # in-place update to each of them in the v8 apply.
  assert {
    condition = alltrue([
      for tags in [
        aws_iam_role.api_handler[0].tags,
        aws_iam_role.brainstore[0].tags,
        aws_iam_role.billing_cron_schedule[0].tags,
        aws_iam_policy.api_handler[0].tags,
        aws_iam_instance_profile.brainstore[0].tags,
      ] : tags.BraintrustIAMOwner == "braintrust" && !contains(keys(tags), "BraintrustIAMDeploymentRegion") && !contains(keys(tags), "BraintrustIAMConfigHash")
    ])
    error_message = "The managed call must set neither input tag."
  }
}

# The external call computes the same hash as the standalone call for the same
# inputs. Passing means the lookups' hash tag, pinned from the standalone run
# above, equals the hash this call computes. The standalone call also sets inputs
# that are standalone only, which stay out of the hash.
run "computes_same_inputs_hash_on_both_calls" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    create_iam                  = false
    enable_quarantine_vpc       = true
    enable_quarantine_pruner    = true
    existing_quarantine_vpc_id  = "vpc-0123456789abcdef0"
    custom_ca_bundle_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/ca-bundle-AbCdEf"
    brainstore_enable_export    = true
  }

  override_data {
    target = data.aws_iam_role.external
    values = {
      arn  = "arn:aws:iam::123456789012:role/mock"
      path = "/"
      tags = {
        BraintrustIAMOwner            = "customer"
        BraintrustIAMDeploymentRegion = "us-east-1"
        BraintrustIAMConfigHash       = "e869991537039bffd5557e132cf9cd3278d7e96d56575353a4e078bb61174b2f"
      }
    }
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"brainstore_enable_export\":true,\"custom_ca_bundle_secret_arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/ca-bundle-AbCdEf\",\"deployment_name\":\"bt-test\",\"enable_quarantine_pruner\":true,\"enable_quarantine_vpc\":true,\"existing_quarantine_vpc_id\":\"vpc-0123456789abcdef0\"}"
    error_message = "The external call must canonicalize the same inputs as the standalone call."
  }
}

# The reference for the run below: every optional string left unset.
run "renders_brainstore_secrets_policy_with_optional_strings_unset" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "customer"
  }

  assert {
    condition     = strcontains(aws_iam_role_policy.brainstore_secrets_access[0].policy, "DatabaseSecret-*") && sha256(aws_iam_role_policy.brainstore_secrets_access[0].policy) == "812c325b8cbaa71f7c03eb27753bff291bd77aa31cab95318f3f175f6759a0cd"
    error_message = "With no override secret, the Brainstore secrets policy must grant the module-created database secret. The pinned hash is the SHA-256 of its JSON, which the next run compares."
  }
}

# The gateway policies' counts test whether these inputs are set, so an empty string is
# rejected rather than treated as unset. A caller may create either ARN in the same apply.
run "rejects_empty_custom_ca_bundle_secret_arn" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    custom_ca_bundle_secret_arn = ""
  }

  expect_failures = [var.custom_ca_bundle_secret_arn]
}

run "rejects_empty_ai_gateway_usage_signing_key_arn" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    ai_gateway_usage_signing_key = { arn = "" }
  }

  expect_failures = [var.ai_gateway_usage_signing_key]
}

run "plans_with_caller_created_ca_bundle_and_signing_key_arns" {
  command = plan
  module { source = "./tests/fixtures/external-iam-caller-created-arns" }
}

# An empty string means unset for the policies as well as the hash. Otherwise "" could
# drop a grant, such as the module-created database secret, while the hash still matched.
run "treats_empty_and_null_inputs_alike_in_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                                           = "customer"
    kms_key_arn                                         = ""
    custom_ca_bundle_kms_key_arn                        = ""
    existing_brainstore_s3_bucket_arn                   = ""
    existing_brainstore_s3_bucket_kms_key_arn           = ""
    existing_attachment_s3_bucket_arn                   = ""
    existing_attachment_s3_bucket_kms_key_arn           = ""
    existing_quarantine_vpc_id                          = ""
    postgres_connection_override_credentials_secret_arn = ""
    existing_brainstore_license_key_secret              = null
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"deployment_name\":\"bt-test\"}" && aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
    error_message = "An empty string must hash the same as an input that is left out."
  }

  assert {
    condition     = sha256(aws_iam_role_policy.brainstore_secrets_access[0].policy) == "812c325b8cbaa71f7c03eb27753bff291bd77aa31cab95318f3f175f6759a0cd"
    error_message = "An empty string must render the same Brainstore secrets policy as an unset input."
  }
}

# The license secret is the one nested input. Its KMS key is an optional string like
# the others, so an empty one counts as unset.
run "treats_empty_license_kms_key_as_unset_in_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner = "customer"
    existing_brainstore_license_key_secret = {
      arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/license-AbCdEf"
      kms_key_arn = ""
    }
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"deployment_name\":\"bt-test\",\"existing_brainstore_license_key_secret\":{\"arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/license-AbCdEf\",\"kms_key_arn\":null}}" && aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "e16d43e2bbd59431b4d5e8ec618f2ccf48837273852ca92c2766f0c636e64b31"
    error_message = "An empty license KMS key must hash like a missing one."
  }
}

# Order and duplicates change no permission, so they change no hash. An extra
# secret's environment variable name and :json-key: suffix change none either.
run "ignores_list_order_in_inputs_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                          = "customer"
    external_attachment_s3_bucket_arns = ["arn:aws:s3:::external-b", "arn:aws:s3:::external-a", "arn:aws:s3:::external-b"]
    braintrust_api_extra_secrets = [
      { name = "TWO", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/extra-two-AbCdEf:key::" },
      { name = "ONE", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/extra-one-AbCdEf" },
      { name = "ONE_AGAIN", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/extra-one-AbCdEf:other::" },
    ]
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"braintrust_api_extra_secret_arns\":[\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/extra-one-AbCdEf\",\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/extra-two-AbCdEf\"],\"deployment_name\":\"bt-test\",\"external_attachment_s3_bucket_arns\":[\"arn:aws:s3:::external-a\",\"arn:aws:s3:::external-b\"]}" && aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "b34c51c4030bcadceda8edb89929cadf89c728dab936b2c0454a6fb2ff7e234e"
    error_message = "The hash must sort and deduplicate list inputs and count only each extra secret's ARN."
  }
}

# The API and gateway execution roles read different secrets, so a secret moved from
# one list to the other must change the hash.
run "distinguishes_extra_secret_lists_in_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                          = "customer"
    external_attachment_s3_bucket_arns = ["arn:aws:s3:::external-a", "arn:aws:s3:::external-b"]
    braintrust_api_extra_secrets       = [{ name = "TWO", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/extra-two-AbCdEf" }]
    ai_gateway_extra_secrets           = [{ name = "ONE", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/extra-one-AbCdEf" }]
  }

  assert {
    condition     = aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "44b9db3927ac484596a0c4ca80f2af1fb93bc1b1d4856809ffde4afd596674f3" && "44b9db3927ac484596a0c4ca80f2af1fb93bc1b1d4856809ffde4afd596674f3" != "b34c51c4030bcadceda8edb89929cadf89c728dab936b2c0454a6fb2ff7e234e"
    error_message = "Moving a secret from the API list to the gateway list must change the hash."
  }
}

# With every input at its default the hashed JSON is exactly the deployment name, so
# a later release that adds a hashed input with an off default changes no existing
# stack's hash. The set below names each default explicitly, empty lists included.
run "drops_default_inputs_from_config_hash" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                                  = "customer"
    enable_quarantine_vpc                      = false
    enable_quarantine_pruner                   = false
    brainstore_enable_export                   = false
    use_postgres_connection_override           = false
    database_credentials_kms_key_arn           = ""
    external_attachment_s3_bucket_arns         = []
    external_attachment_s3_bucket_kms_key_arns = []
    braintrust_api_extra_secrets               = []
    ai_gateway_extra_secrets                   = []
    brainstore_extra_secrets                   = []
  }

  assert {
    condition = (
      jsonencode(output.policy_inputs) == "{\"deployment_name\":\"bt-test\"}"
      && !contains([for statement in jsondecode(aws_iam_role_policy.brainstore_secrets_access[0].policy).Statement : try(statement.Sid, "")], "AllowKMSDecryptDatabaseCredentialsKeyForSecretsManager")
    )
    error_message = "An all-default input set must hash the JSON that holds only the deployment name, and an empty database key must add no grant."
  }

  assert {
    condition     = aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == sha256("{\"deployment_name\":\"bt-test\"}")
    error_message = "The hash tag must be the SHA-256 of the canonical JSON."
  }
}

# existing_quarantine_vpc_id shapes a policy only with quarantine on, and only the
# two quarantine policies read it. A leftover value on one call, with quarantine off,
# must not fail a plan whose policies match.
run "ignores_quarantine_vpc_id_when_quarantine_is_off" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                  = "customer"
    enable_quarantine_vpc      = false
    existing_quarantine_vpc_id = "vpc-0123456789abcdef0"
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"deployment_name\":\"bt-test\"}" && aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
    error_message = "A quarantine VPC ID with quarantine off must stay out of the hash."
  }

  assert {
    condition     = length(aws_iam_policy.api_handler_quarantine) == 0 && length(aws_iam_role_policy.quarantine_warmup) == 0
    error_message = "With quarantine off, no policy may read the quarantine VPC ID, which is why it stays out of the hash."
  }
}

# The transcript log group shapes a policy only when ECS Exec or Brainstore SSM is on.
run "ignores_transcript_log_group_when_no_exec_or_ssm_gate_is_on" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                             = "customer"
    diagnostics_transcript_log_group_name = "/braintrust/bt-test/diagnostics"
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"deployment_name\":\"bt-test\"}" && aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
    error_message = "A transcript log group with ECS Exec and Brainstore SSM off must stay out of the hash."
  }

  assert {
    condition = (
      length(aws_iam_role_policy.brainstore_diagnostics_transcripts) == 0
      && length(aws_iam_role_policy.api_handler_diagnostics_transcripts) == 0
      && length(aws_iam_role_policy.gateway_task_diagnostics_transcripts) == 0
      && length(aws_iam_role_policy.gateway_task_diagnostics_execute_command) == 0
    )
    error_message = "With every Exec and SSM gate off, no policy may read the transcript log group, which is why it stays out of the hash."
  }
}

# Without a transcript log group, the ECS Exec flags add no policy, so turning
# them on must not change the hash. Otherwise the stack's plan fails on the hash
# until security applies a tags-only change.
run "ignores_ecs_exec_flags_without_transcript_log_group" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                         = "customer"
    api_ecs_enable_execute_command    = true
    ai_gateway_enable_execute_command = true
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"deployment_name\":\"bt-test\"}" && aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "3a8654887effef3376d0ba4cf1b497329ddb84a846e56f2833da91ecd70b11c1"
    error_message = "With no transcript log group, the ECS Exec flags must stay out of the hash."
  }

  assert {
    condition = (
      length(aws_iam_role_policy.api_handler_diagnostics_transcripts) == 0
      && length(aws_iam_role_policy.gateway_task_diagnostics_transcripts) == 0
      && length(aws_iam_role_policy.gateway_task_diagnostics_execute_command) == 0
    )
    error_message = "With no transcript log group, the ECS Exec flags must add no policy, which is why they stay out of the hash."
  }
}

run "includes_transcript_log_group_when_one_gate_is_on" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                             = "customer"
    enable_brainstore_ec2_ssm             = true
    diagnostics_transcript_log_group_name = "/braintrust/bt-test/diagnostics"
  }

  assert {
    condition     = aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "736a5b69ab71d47ac5eb86dde2c759421e8f006b5ca7695807996e06479f9925" && length(aws_iam_role_policy.brainstore_diagnostics_transcripts) == 1
    error_message = "With a gate on, the transcript log group must be in the hash, and a policy must read it."
  }
}

# The hashed key list and the canonicalization are part of the module's interface
# from v8.0.0, because they decide every external stack's hash. A release that
# changes either makes every external stack's plan fail until security applies again
# at that version, and its notes must say so. These two runs fail on such a change.
# This one pins the hash of a fixed set that includes an empty list.
# External EKS has no ECS trust, so each run sets enable_eks_pod_identity. That
# input is not hashed.
run "pins_config_hash_inputs_and_value" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                                           = "customer"
    use_deployment_mode_external_eks                    = true
    enable_eks_pod_identity                             = true
    internal_observability_enabled                      = true
    enable_quarantine_vpc                               = true
    enable_quarantine_pruner                            = true
    enable_brainstore_ec2_ssm                           = true
    brainstore_enable_export                            = true
    api_ecs_enable_execute_command                      = true
    ai_gateway_enable_execute_command                   = true
    use_postgres_connection_override                    = true
    postgres_connection_override_credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/database-credentials-AbCdEf"
    kms_key_arn                                         = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222"
    custom_ca_bundle_secret_arn                         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/ca-bundle-AbCdEf"
    custom_ca_bundle_kms_key_arn                        = "arn:aws:kms:us-east-1:123456789012:key/33333333-3333-3333-3333-333333333333"
    existing_brainstore_license_key_secret = {
      arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/license-AbCdEf"
      kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/44444444-4444-4444-4444-444444444444"
    }
    existing_brainstore_s3_bucket_arn         = "arn:aws:s3:::caller-brainstore"
    existing_brainstore_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/55555555-5555-5555-5555-555555555555"
    existing_attachment_s3_bucket_arn         = "arn:aws:s3:::caller-attachments"
    existing_attachment_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/66666666-6666-6666-6666-666666666666"
    external_attachment_s3_bucket_arns        = ["arn:aws:s3:::external-b", "arn:aws:s3:::external-a"]
    external_attachment_s3_bucket_kms_key_arns = [
      "arn:aws:kms:us-east-1:123456789012:key/88888888-8888-8888-8888-888888888888",
      "arn:aws:kms:us-east-1:123456789012:key/77777777-7777-7777-7777-777777777777",
    ]
    existing_quarantine_vpc_id            = "vpc-0123456789abcdef0"
    diagnostics_transcript_log_group_name = "/braintrust/bt-test/diagnostics"
    braintrust_api_extra_secrets          = [{ name = "API_EXTRA", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/api-extra-AbCdEf:token::" }]
    ai_gateway_extra_secrets              = []
    ai_gateway_usage_signing_key          = { arn = "arn:aws:kms:us-east-1:123456789012:key/99999999-9999-9999-9999-999999999999" }
    function_secret_keys                  = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/function-keyring-AbCdEf" }
    service_token_secret_keys             = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/service-token-keyring-AbCdEf" }
  }

  assert {
    condition     = jsonencode(keys(output.policy_inputs)) == "[\"ai_gateway_enable_execute_command\",\"ai_gateway_usage_signing_key_arn\",\"api_ecs_enable_execute_command\",\"brainstore_enable_export\",\"braintrust_api_extra_secret_arns\",\"custom_ca_bundle_kms_key_arn\",\"custom_ca_bundle_secret_arn\",\"deployment_name\",\"diagnostics_transcript_log_group_name\",\"enable_brainstore_ec2_ssm\",\"enable_quarantine_pruner\",\"enable_quarantine_vpc\",\"existing_attachment_s3_bucket_arn\",\"existing_attachment_s3_bucket_kms_key_arn\",\"existing_brainstore_license_key_secret\",\"existing_brainstore_s3_bucket_arn\",\"existing_brainstore_s3_bucket_kms_key_arn\",\"existing_quarantine_vpc_id\",\"external_attachment_s3_bucket_arns\",\"external_attachment_s3_bucket_kms_key_arns\",\"function_secret_keys_secret_arn\",\"internal_observability_enabled\",\"kms_key_arn\",\"postgres_connection_override_credentials_secret_arn\",\"service_token_secret_keys_secret_arn\",\"use_deployment_mode_external_eks\",\"use_postgres_connection_override\"]"
    error_message = "The hashed inputs changed. See the comment above this run before changing them."
  }

  assert {
    condition     = aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "a045b1bf61541bf97061f1251432fd50758ee3afa5fa57b44ad439879f44dd58"
    error_message = "The hash of the fixed input set changed. See the comment above this run before changing the canonicalization."
  }
}

# This one sets every hashed input to a value that none of the others share, and
# asserts the exact object. A key wired to the wrong variable changes the object, and
# so the hash. A wrong key list fails the pin above.
run "hashes_every_input_with_its_own_value" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                                           = "customer"
    use_deployment_mode_external_eks                    = true
    enable_eks_pod_identity                             = true
    internal_observability_enabled                      = true
    enable_quarantine_vpc                               = true
    enable_quarantine_pruner                            = true
    enable_brainstore_ec2_ssm                           = true
    brainstore_enable_export                            = true
    api_ecs_enable_execute_command                      = true
    ai_gateway_enable_execute_command                   = true
    use_postgres_connection_override                    = true
    postgres_connection_override_credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/database-credentials-AbCdEf"
    kms_key_arn                                         = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222"
    custom_ca_bundle_secret_arn                         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/ca-bundle-AbCdEf"
    custom_ca_bundle_kms_key_arn                        = "arn:aws:kms:us-east-1:123456789012:key/33333333-3333-3333-3333-333333333333"
    existing_brainstore_license_key_secret = {
      arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/license-AbCdEf"
      kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/44444444-4444-4444-4444-444444444444"
    }
    existing_brainstore_s3_bucket_arn         = "arn:aws:s3:::caller-brainstore"
    existing_brainstore_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/55555555-5555-5555-5555-555555555555"
    existing_attachment_s3_bucket_arn         = "arn:aws:s3:::caller-attachments"
    existing_attachment_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/66666666-6666-6666-6666-666666666666"
    external_attachment_s3_bucket_arns        = ["arn:aws:s3:::external-b", "arn:aws:s3:::external-a"]
    external_attachment_s3_bucket_kms_key_arns = [
      "arn:aws:kms:us-east-1:123456789012:key/88888888-8888-8888-8888-888888888888",
      "arn:aws:kms:us-east-1:123456789012:key/77777777-7777-7777-7777-777777777777",
    ]
    database_credentials_kms_key_arn      = "arn:aws:kms:us-east-1:123456789012:key/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    existing_quarantine_vpc_id            = "vpc-0123456789abcdef0"
    diagnostics_transcript_log_group_name = "/braintrust/bt-test/diagnostics"
    braintrust_api_extra_secrets          = [{ name = "API_EXTRA", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/api-extra-AbCdEf:token::" }]
    ai_gateway_extra_secrets              = [{ name = "GATEWAY_EXTRA", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/gateway-extra-AbCdEf" }]
    brainstore_extra_secrets              = [{ name = "BRAINSTORE_EXTRA", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/brainstore-extra-AbCdEf" }]
    ai_gateway_usage_signing_key          = { arn = "arn:aws:kms:us-east-1:123456789012:key/99999999-9999-9999-9999-999999999999" }
    function_secret_keys                  = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/function-keyring-AbCdEf" }
    service_token_secret_keys             = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/service-token-keyring-AbCdEf" }
  }

  assert {
    condition     = jsonencode(keys(output.policy_inputs)) == "[\"ai_gateway_enable_execute_command\",\"ai_gateway_extra_secret_arns\",\"ai_gateway_usage_signing_key_arn\",\"api_ecs_enable_execute_command\",\"brainstore_enable_export\",\"braintrust_api_extra_secret_arns\",\"custom_ca_bundle_kms_key_arn\",\"custom_ca_bundle_secret_arn\",\"database_credentials_kms_key_arn\",\"deployment_name\",\"diagnostics_transcript_log_group_name\",\"enable_brainstore_ec2_ssm\",\"enable_quarantine_pruner\",\"enable_quarantine_vpc\",\"existing_attachment_s3_bucket_arn\",\"existing_attachment_s3_bucket_kms_key_arn\",\"existing_brainstore_license_key_secret\",\"existing_brainstore_s3_bucket_arn\",\"existing_brainstore_s3_bucket_kms_key_arn\",\"existing_quarantine_vpc_id\",\"external_attachment_s3_bucket_arns\",\"external_attachment_s3_bucket_kms_key_arns\",\"function_secret_keys_secret_arn\",\"internal_observability_enabled\",\"kms_key_arn\",\"postgres_connection_override_credentials_secret_arn\",\"service_token_secret_keys_secret_arn\",\"use_deployment_mode_external_eks\",\"use_postgres_connection_override\"]" && length(keys(output.policy_inputs)) == 29
    error_message = "With every input set in external EKS mode, all 29 hashed keys must be present. EC2-only brainstore_extra_secret_arns is excluded."
  }

  assert {
    condition     = jsonencode(output.policy_inputs) == "{\"ai_gateway_enable_execute_command\":true,\"ai_gateway_extra_secret_arns\":[\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/gateway-extra-AbCdEf\"],\"ai_gateway_usage_signing_key_arn\":\"arn:aws:kms:us-east-1:123456789012:key/99999999-9999-9999-9999-999999999999\",\"api_ecs_enable_execute_command\":true,\"brainstore_enable_export\":true,\"braintrust_api_extra_secret_arns\":[\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/api-extra-AbCdEf\"],\"custom_ca_bundle_kms_key_arn\":\"arn:aws:kms:us-east-1:123456789012:key/33333333-3333-3333-3333-333333333333\",\"custom_ca_bundle_secret_arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/ca-bundle-AbCdEf\",\"database_credentials_kms_key_arn\":\"arn:aws:kms:us-east-1:123456789012:key/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa\",\"deployment_name\":\"bt-test\",\"diagnostics_transcript_log_group_name\":\"/braintrust/bt-test/diagnostics\",\"enable_brainstore_ec2_ssm\":true,\"enable_quarantine_pruner\":true,\"enable_quarantine_vpc\":true,\"existing_attachment_s3_bucket_arn\":\"arn:aws:s3:::caller-attachments\",\"existing_attachment_s3_bucket_kms_key_arn\":\"arn:aws:kms:us-east-1:123456789012:key/66666666-6666-6666-6666-666666666666\",\"existing_brainstore_license_key_secret\":{\"arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/license-AbCdEf\",\"kms_key_arn\":\"arn:aws:kms:us-east-1:123456789012:key/44444444-4444-4444-4444-444444444444\"},\"existing_brainstore_s3_bucket_arn\":\"arn:aws:s3:::caller-brainstore\",\"existing_brainstore_s3_bucket_kms_key_arn\":\"arn:aws:kms:us-east-1:123456789012:key/55555555-5555-5555-5555-555555555555\",\"existing_quarantine_vpc_id\":\"vpc-0123456789abcdef0\",\"external_attachment_s3_bucket_arns\":[\"arn:aws:s3:::external-a\",\"arn:aws:s3:::external-b\"],\"external_attachment_s3_bucket_kms_key_arns\":[\"arn:aws:kms:us-east-1:123456789012:key/77777777-7777-7777-7777-777777777777\",\"arn:aws:kms:us-east-1:123456789012:key/88888888-8888-8888-8888-888888888888\"],\"function_secret_keys_secret_arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/function-keyring-AbCdEf\",\"internal_observability_enabled\":true,\"kms_key_arn\":\"arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222\",\"postgres_connection_override_credentials_secret_arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/database-credentials-AbCdEf\",\"service_token_secret_keys_secret_arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/service-token-keyring-AbCdEf\",\"use_deployment_mode_external_eks\":true,\"use_postgres_connection_override\":true}"
    error_message = "Each hashed key must carry its own variable's canonical value."
  }

  assert {
    condition     = aws_iam_role.api_handler[0].tags.BraintrustIAMConfigHash == "c7fe702bdb9bdd9c0da03ed6bd91c86d271585d9fd0204e7e5ae77439e7f5f17"
    error_message = "The hash must be the SHA-256 of the canonical JSON of the whole set."
  }
}
