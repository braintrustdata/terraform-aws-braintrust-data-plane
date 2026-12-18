# The API, Brainstore and database monitoring roles ignore name changes, because
# some managed stacks run with older physical names. A standalone call
# (iam_owner = "customer") can't keep a name the stack that looks it up no longer
# uses, so a rename or a removed override fails its plan instead. Each state applies
# a call and plans a change against it. The mock provider creates no AWS resources.

mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/test" }
  }
}

variables {
  deployment_name = "bt-test"
  region          = "us-east-1"
  account_id      = "123456789012"
  iam_owner       = "customer"

  override_iam_names = {
    "role.api_handler"   = { name = "security-api" }
    "role.brainstore"    = { name = "security-brainstore" }
    "role.db_monitoring" = { name = "security-db-monitoring" }
  }
}

run "creates_standalone_roles_with_custom_names" {
  command   = apply
  state_key = "custom_names"
  module { source = "./modules/iam" }

  assert {
    condition = (
      aws_iam_role.api_handler[0].name == "security-api"
      && aws_iam_role.brainstore[0].name == "security-brainstore"
      && aws_iam_role.db_monitoring[0].name == "security-db-monitoring"
    )
    error_message = "A standalone call must create each role with its override name."
  }
}

run "accepts_unchanged_overrides" {
  command   = plan
  state_key = "custom_names"
  module { source = "./modules/iam" }
}

run "rejects_renamed_standalone_roles" {
  command   = plan
  state_key = "custom_names"
  module { source = "./modules/iam" }

  variables {
    override_iam_names = {
      "role.api_handler"   = { name = "security-api-2" }
      "role.brainstore"    = { name = "security-brainstore-2" }
      "role.db_monitoring" = { name = "security-db-monitoring-2" }
    }
  }

  expect_failures = [aws_iam_role.api_handler, aws_iam_role.brainstore, aws_iam_role.db_monitoring]
}

run "rejects_removed_overrides_on_standalone_roles" {
  command   = plan
  state_key = "custom_names"
  module { source = "./modules/iam" }

  variables {
    override_iam_names = {}
  }

  expect_failures = [aws_iam_role.api_handler, aws_iam_role.brainstore, aws_iam_role.db_monitoring]
}

# The rename that docs/customer-managed-iam.md documents: a replaced role takes the new name,
# so the guard passes.
run "renames_standalone_roles_when_they_are_replaced" {
  command   = plan
  state_key = "custom_names"
  module { source = "./modules/iam" }

  variables {
    override_iam_names = {
      "role.api_handler"   = { name = "security-api-2" }
      "role.brainstore"    = { name = "security-brainstore-2" }
      "role.db_monitoring" = { name = "security-db-monitoring-2" }
    }
  }

  plan_options {
    replace = [aws_iam_role.api_handler[0], aws_iam_role.brainstore[0], aws_iam_role.db_monitoring[0]]
  }

  assert {
    condition = (
      aws_iam_role.api_handler[0].name == "security-api-2"
      && aws_iam_role.brainstore[0].name == "security-brainstore-2"
      && aws_iam_role.db_monitoring[0].name == "security-db-monitoring-2"
    )
    error_message = "A replaced standalone role must take its new override name."
  }
}

run "creates_standalone_roles_with_default_names" {
  command   = apply
  state_key = "default_names"
  module { source = "./modules/iam" }

  variables {
    override_iam_names = {}
  }

  assert {
    condition = (
      aws_iam_role.api_handler[0].name == "bt-test-APIHandlerRole"
      && aws_iam_role.brainstore[0].name == "bt-test-brainstore-ec2-role"
      && aws_iam_role.db_monitoring[0].name == "bt-test-db-monitoring"
    )
    error_message = "A standalone call without overrides must create each role with its default name."
  }
}

# The managed call stands in for a stack whose roles have older physical names by
# applying with overrides, then plans with the root module's empty map.
run "creates_managed_roles_with_older_names" {
  command   = apply
  state_key = "managed"
  module { source = "./modules/iam" }

  variables {
    iam_owner = "braintrust"
    override_iam_names = {
      "role.api_handler"   = { name = "bt-test-legacy-api" }
      "role.brainstore"    = { name = "bt-test-legacy-brainstore" }
      "role.db_monitoring" = { name = "bt-test-legacy-db-monitoring" }
    }
    created_resources = {
      kms_key_arn                               = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
      database_url_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseUrl-AbCdEf"
      function_tools_secret_arn                 = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/FunctionToolsSecret-AbCdEf"
      redis_url_secret_arn                      = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/RedisUrl-AbCdEf"
      brainstore_license_key_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/brainstore/license-key-AbCdEf"
      internal_observability_api_key_secret_arn = ""
      database_secret_arn                       = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseSecret-AbCdEf"
      brainstore_s3_bucket_arn                  = "arn:aws:s3:::bt-test-brainstore-1"
      code_bundle_s3_bucket_arn                 = "arn:aws:s3:::bt-test-code-bundles-1"
      lambda_responses_s3_bucket_arn            = "arn:aws:s3:::bt-test-lambda-responses-1"
      quarantine_vpc_id                         = "vpc-87654321"
    }
    brainstore_deployment_log_group_arn = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
    brainstore_asg_names                = ["bt-test-brainstore-reader-123", "bt-test-brainstore-writer-456"]
  }
}

run "keeps_older_names_on_managed_roles" {
  command   = plan
  state_key = "managed"
  module { source = "./modules/iam" }

  variables {
    iam_owner          = "braintrust"
    override_iam_names = {}
    created_resources = {
      kms_key_arn                               = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
      database_url_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseUrl-AbCdEf"
      function_tools_secret_arn                 = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/FunctionToolsSecret-AbCdEf"
      redis_url_secret_arn                      = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/RedisUrl-AbCdEf"
      brainstore_license_key_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/brainstore/license-key-AbCdEf"
      internal_observability_api_key_secret_arn = ""
      database_secret_arn                       = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseSecret-AbCdEf"
      brainstore_s3_bucket_arn                  = "arn:aws:s3:::bt-test-brainstore-1"
      code_bundle_s3_bucket_arn                 = "arn:aws:s3:::bt-test-code-bundles-1"
      lambda_responses_s3_bucket_arn            = "arn:aws:s3:::bt-test-lambda-responses-1"
      quarantine_vpc_id                         = "vpc-87654321"
    }
    brainstore_deployment_log_group_arn = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
    brainstore_asg_names                = ["bt-test-brainstore-reader-123", "bt-test-brainstore-writer-456"]
  }

  assert {
    condition = (
      aws_iam_role.api_handler[0].name == "bt-test-legacy-api"
      && aws_iam_role.brainstore[0].name == "bt-test-legacy-brainstore"
      && aws_iam_role.db_monitoring[0].name == "bt-test-legacy-db-monitoring"
    )
    error_message = "A managed call must keep each role's older physical name."
  }
}
