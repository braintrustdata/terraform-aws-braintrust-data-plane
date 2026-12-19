mock_provider "aws" {
  source = "./tests/mocks/aws"
}
mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

# Every run with the guard on reads the key through its alias. Answer it as an
# enabled key unless a run overrides the lookup itself.
override_data {
  target = data.aws_kms_key.frozen_key_state
  values = { key_state = "Enabled" }
}

# The runs below fall into three scenarios, and each scenario's runs share one
# state and depend on the runs before them, so the order matters.
#
# Scenario 1, the default stack: the key is applied without the guard, then the
# guard is turned on in a later apply, which is the order MIGRATION_V8.md asks for.
# The plan-only runs after it check the guard against that state.

run "creates_no_guard_by_default" {
  command = plan
  module { source = "./modules/kms" }
  variables { deployment_name = "bt-test" }

  assert {
    condition     = length(terraform_data.kms_key_freeze) == 0
    error_message = "The freeze guard must not exist unless enable_kms_key_freeze is set."
  }
}

run "applies_key_without_guard" {
  command = apply
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = false
  }

  assert {
    condition     = length(terraform_data.kms_key_freeze) == 0
    error_message = "The freeze guard must not exist when enable_kms_key_freeze is false."
  }
}

run "installs_guard_against_unchanged_key" {
  command = apply
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }

  assert {
    condition     = length(terraform_data.kms_key_freeze) == 1
    error_message = "Turning on enable_kms_key_freeze must create exactly one guard."
  }

  assert {
    condition     = terraform_data.kms_key_freeze[0].output.alias_name == "alias/braintrust/bt-test"
    error_message = "The guard must store the alias name it protects."
  }
}

run "stores_every_protected_attribute" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }

  # The exact set, so a key added to or dropped from the guard fails here. This
  # includes rotation_period_in_days staying out, which the module doesn't set.
  assert {
    condition = toset(keys(terraform_data.kms_key_freeze[0].output)) == toset([
      "policy",
      "description",
      "is_enabled",
      "enable_key_rotation",
      "tags",
      "tags_all",
      "region",
      "key_usage",
      "customer_master_key_spec",
      "multi_region",
      "custom_key_store_id",
      "xks_key_id",
      "key_id",
      "alias_name",
      "alias_target_key_id",
    ])
    error_message = "The guard must store exactly the protected key and alias attributes, and no others."
  }
}

# This run has no assert block. It passes by not failing, which proves the guard's
# postcondition accepts a plan that changes nothing.
run "passes_plan_with_no_key_changes" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
}

run "rejects_key_policy_change_when_frozen" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    additional_key_policies = [{
      Sid       = "AllowTestRead"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::123456789012:root" }
      Action    = "kms:DescribeKey"
      Resource  = "*"
    }]
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "preserves_the_frozen_key_during_policy_handoff" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    manage_key_policy     = false
  }

  assert {
    condition     = terraform_data.kms_key_freeze[0].output.key_id == aws_kms_key.braintrust.key_id
    error_message = "Policy handoff must retain the frozen key identity."
  }
}

run "protects_frozen_tags_after_policy_handoff" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    manage_key_policy     = false
    custom_tags           = { Team = "security" }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_tag_change_when_frozen" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    custom_tags           = { Team = "security" }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

# The lookup finds the key through its alias, so these runs answer it with
# override_data. The mock would otherwise return a random key state.
run "rejects_key_pending_deletion" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_data {
    target = data.aws_kms_key.frozen_key_state
    values = { key_state = "PendingDeletion" }
  }
  expect_failures = [data.aws_kms_key.frozen_key_state]
}

# This run has no assert block. It passes by not failing, which proves the
# lookup's postcondition accepts a key that isn't scheduled for deletion.
run "accepts_enabled_key_when_frozen" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_data {
    target = data.aws_kms_key.frozen_key_state
    values = { key_state = "Enabled" }
  }
}

run "skips_key_state_lookup_when_freeze_is_off" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = false
  }

  assert {
    condition     = length(data.aws_kms_key.frozen_key_state) == 0
    error_message = "The key state lookup must not exist unless enable_kms_key_freeze is set."
  }
}

run "removes_guard_when_turned_off" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = false
    custom_tags           = { Team = "security" }
  }

  assert {
    condition     = length(terraform_data.kms_key_freeze) == 0
    error_message = "Turning off enable_kms_key_freeze must remove the guard."
  }
}

run "rejects_freeze_guard_with_caller_kms_key" {
  command = plan
  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    kms_key_arn            = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
    enable_kms_key_freeze  = true
  }
  expect_failures = [var.enable_kms_key_freeze]
}

# Scenario 2, the tag re-baseline: this is how a frozen stack changes a tag. The
# key gets the tag while the guard is off, then the guard is turned back on, which
# stores the new values, and later plans are checked against that new baseline.

run "applies_key_with_custom_tags_before_freeze" {
  command = apply
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = false
    custom_tags           = { Team = "security" }
  }
}

run "freezes_key_with_custom_tags" {
  command = apply
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    custom_tags           = { Team = "security" }
  }
}

run "passes_unchanged_plan_after_rebaseline" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    custom_tags           = { Team = "security" }
  }
}

run "rejects_dropping_a_tag_after_rebaseline" {
  command = plan
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    custom_tags           = {}
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

# Scenario 3, a new stack: the guard is turned on in the apply that creates the
# key. This scenario uses its own state, `new_stack`. These runs are mocked only,
# so they don't show how the real create-then-read path behaves, where the
# provider fills in values after the apply. On a real provider this fails at plan
# time, because the pending-deletion lookup can't find the alias before the first
# apply creates it, so the run answers the lookup with override_data.
# MIGRATION_V8.md says to turn the guard on in a later apply.

run "freezes_key_in_the_apply_that_creates_it" {
  command   = apply
  state_key = "new_stack"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_data {
    target = data.aws_kms_key.frozen_key_state
    values = { key_state = "Enabled" }
  }
}

run "passes_unchanged_plan_after_freezing_at_creation" {
  command   = plan
  state_key = "new_stack"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
}

# Scenario 4, a stack frozen by an older release whose stored output predates some
# protected attributes. This scenario uses its own state, `older_release`. Each
# postcondition reads its stored value through try(), so an attribute the stored
# output lacks isn't protected until the operator re-baselines, and a plan doesn't
# fail with "Unsupported attribute". The first run overrides the guard's stored
# output to hold only `tags`, which stands for a release that protected only tags.

run "stores_output_from_a_release_that_protected_only_tags" {
  command   = apply
  state_key = "older_release"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = {
      output = {
        # A map, like the tags the guard stores. An object would never equal one.
        tags = tomap({
          BraintrustDeploymentName = "bt-test"
          Name                     = "bt-test-main"
        })
      }
    }
  }

  assert {
    condition     = keys(terraform_data.kms_key_freeze[0].output) == ["tags"]
    error_message = "The override must leave the stored output holding only tags, or the runs below prove nothing."
  }
}

run "accepts_stored_output_without_a_new_protected_key" {
  command   = plan
  state_key = "older_release"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    additional_key_policies = [{
      Sid       = "AllowTestRead"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::123456789012:root" }
      Action    = "kms:DescribeKey"
      Resource  = "*"
    }]
  }

  assert {
    condition     = !contains(keys(terraform_data.kms_key_freeze[0].output), "policy")
    error_message = "The stored output must lack the policy, or this run doesn't test the try() fallback."
  }
}

run "rejects_change_to_a_protected_key_the_stored_output_holds" {
  command   = plan
  state_key = "older_release"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    custom_tags           = { Team = "security" }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

# Scenario 5, a planned key replacement. -replace on the key makes key_id and the
# alias target unknown, and the custom tag adds one known mismatch. The guard must
# fail at plan time on the known one. A single comparison of the whole stored
# object returned unknown instead of false here, so Terraform deferred it to apply
# and the replacement went ahead. This scenario uses its own state, `replacement`.

run "applies_key_without_guard_before_replacement" {
  command   = apply
  state_key = "replacement"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = false
  }
}

run "installs_guard_before_replacement" {
  command   = apply
  state_key = "replacement"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
}

run "rejects_known_change_planned_with_a_key_replacement" {
  command   = plan
  state_key = "replacement"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
    custom_tags           = { Team = "security" }
  }
  plan_options {
    replace = [aws_kms_key.braintrust]
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

# Scenario 6, one postcondition at a time. Each run applies the guard with its
# stored output overridden to hold one attribute with a value that differs from
# the configuration. Every other attribute is missing from that output, so its
# postcondition passes through try(), and only the postcondition for the
# overridden attribute can fail. A postcondition that reads the wrong stored key,
# or none, leaves its run without the expected failure. policy and tags are
# covered by the plan runs above. Each run has its own state.

run "rejects_a_stored_description_that_differs" {
  command   = apply
  state_key = "stored_description"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { description = "stored by an older release" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_is_enabled_that_differs" {
  command   = apply
  state_key = "stored_is_enabled"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { is_enabled = false } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_enable_key_rotation_that_differs" {
  command   = apply
  state_key = "stored_enable_key_rotation"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { enable_key_rotation = false } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_tags_all_that_differs" {
  command   = apply
  state_key = "stored_tags_all"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { tags_all = tomap({ Team = "security" }) } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_region_that_differs" {
  command   = apply
  state_key = "stored_region"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { region = "eu-west-1" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_key_usage_that_differs" {
  command   = apply
  state_key = "stored_key_usage"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { key_usage = "SIGN_VERIFY" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_customer_master_key_spec_that_differs" {
  command   = apply
  state_key = "stored_customer_master_key_spec"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { customer_master_key_spec = "RSA_2048" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_multi_region_that_differs" {
  command   = apply
  state_key = "stored_multi_region"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { multi_region = true } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_custom_key_store_id_that_differs" {
  command   = apply
  state_key = "stored_custom_key_store_id"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { custom_key_store_id = "cks-0123456789abcdef" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_xks_key_id_that_differs" {
  command   = apply
  state_key = "stored_xks_key_id"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { xks_key_id = "xks-0123456789abcdef" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_key_id_that_differs" {
  command   = apply
  state_key = "stored_key_id"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { key_id = "stale-key-id" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_alias_name_that_differs" {
  command   = apply
  state_key = "stored_alias_name"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { alias_name = "alias/braintrust/other" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}

run "rejects_a_stored_alias_target_key_id_that_differs" {
  command   = apply
  state_key = "stored_alias_target_key_id"
  module { source = "./modules/kms" }
  variables {
    deployment_name       = "bt-test"
    enable_kms_key_freeze = true
  }
  override_resource {
    target = terraform_data.kms_key_freeze
    values = { output = { alias_target_key_id = "stale-key-id" } }
  }
  expect_failures = [terraform_data.kms_key_freeze]
}
