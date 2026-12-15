# Apply invokes MigrateDatabaseFunction unless invoke_database_migrations is false.
# The function stays deployed in both modes.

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

run "invokes_migrations_by_default" {
  command = plan

  assert {
    condition     = var.invoke_database_migrations == true
    error_message = "invoke_database_migrations must default to true"
  }
}

run "skips_migration_invocation" {
  command = plan

  variables {
    invoke_database_migrations = false
  }

  assert {
    condition     = module.services[0].database_migration_id == "not-invoked"
    error_message = "API services must not wait on an invocation that did not run"
  }
}
