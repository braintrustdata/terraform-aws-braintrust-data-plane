# Plan-mode tests for create_database = false.
#
# The credentials secret is expected to contain JSON username/password fields.
# The module must not create an RDS instance in this mode.

mock_provider "aws" {
  source = "./tests/mocks/aws"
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
}

run "module_owned_database_is_default" {
  command = plan

  assert {
    condition     = var.create_database == true
    error_message = "create_database must default to true"
  }

  assert {
    condition     = var.existing_postgres_connection == null
    error_message = "existing_postgres_connection must default to null"
  }

  assert {
    condition     = length(module.database) == 1
    error_message = "the default plan must create the database module"
  }

  assert {
    condition = (
      !contains(keys(module.iam.policy_inputs), "use_postgres_connection_override")
      && !contains(keys(module.iam.policy_inputs), "postgres_connection_override_credentials_secret_arn")
      && !contains(keys(module.iam.policy_inputs), "database_credentials_kms_key_arn")
    )
    error_message = "A module-created database must leave the assembled-secret inputs out of the IAM hash."
  }
}

run "null_storage_iops_does_not_fail_plan" {
  command = plan

  variables {
    postgres_storage_iops = null
  }

  assert {
    condition     = output.monitoring_contract.rds.provisioned_iops_enabled == false
    error_message = "null postgres_storage_iops must not enable provisioned IOPS monitoring"
  }
}

run "existing_database_plans_without_creating_one" {
  command = plan

  variables {
    create_database = false
    existing_postgres_connection = {
      host                    = "database.example.internal"
      credentials_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
      credentials_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    }
  }

  assert {
    condition     = length(module.database) == 0
    error_message = "an existing database must not create the database module"
  }

  assert {
    condition     = local.postgres_host == "database.example.internal"
    error_message = "services must use the caller-provided host"
  }

  assert {
    condition     = local.postgres_port == 5432
    error_message = "the caller-provided port must default to 5432"
  }

  assert {
    condition     = local.postgres_credentials_secret_arn == "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
    error_message = "services must use the caller-provided credentials secret"
  }

  assert {
    condition     = output.postgres_database_identifier == null
    error_message = "the module must not report an identifier for a database it does not create"
  }

  assert {
    condition     = output.rds_security_group_id == null
    error_message = "the module must not report a security group for a database it does not create"
  }

  assert {
    condition     = length(aws_secretsmanager_secret.database_url_override) == 1
    error_message = "the module must store its own connection URL secret"
  }

  assert {
    condition = (
      module.iam.policy_inputs.use_postgres_connection_override == true
      && module.iam.policy_inputs.postgres_connection_override_credentials_secret_arn == "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
      && module.iam.policy_inputs.database_credentials_kms_key_arn == "arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    )
    error_message = "External IAM must hash the assembled URL secret, the caller credentials secret, and its KMS key."
  }
}

run "existing_database_custom_port" {
  command = plan

  variables {
    create_database = false
    existing_postgres_connection = {
      host                   = "database.example.internal"
      port                   = 5433
      credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
    }
  }

  assert {
    condition     = local.postgres_port == 5433
    error_message = "services must use the caller-provided port"
  }

  assert {
    condition = (
      module.iam.policy_inputs.use_postgres_connection_override == true
      && module.iam.policy_inputs.postgres_connection_override_credentials_secret_arn == "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
      && !contains(keys(module.iam.policy_inputs), "database_credentials_kms_key_arn")
    )
    error_message = "An existing database without a customer-managed key must still hash the assembled URL secret and the caller credentials secret."
  }
}

run "rejects_existing_connection_when_creating_database" {
  command = plan

  variables {
    existing_postgres_connection = {
      host                   = "database.example.internal"
      credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
    }
  }

  expect_failures = [var.existing_postgres_connection]
}

run "rejects_override_without_a_module_database" {
  command = plan

  variables {
    create_database = false
    existing_postgres_connection = {
      host                   = "database.example.internal"
      credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-test"
    }
    postgres_connection_override = {
      host = "proxy.example.internal"
    }
  }

  expect_failures = [var.postgres_connection_override]
}
