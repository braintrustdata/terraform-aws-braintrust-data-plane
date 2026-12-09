# The root passes enable_kms_key_freeze through to modules/kms. Every guard run in
# kms_freeze.tftest.hcl targets that module directly, so this run is what catches a
# dropped wiring in main.tf. An assertion can't read a child module's resources, so
# scripts/check-kms-freeze-wiring reads this run's plan and fails unless it plans
# the guard.
mock_provider "aws" {
  source = "./tests/mocks/aws"
}
mock_provider "random" {}
mock_provider "http" {
  source = "./tests/mocks/http"
}

run "plans_freeze_guard_from_the_root" {
  command = plan
  variables {
    deployment_name        = "bt-test"
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    brainstore_license_key = "test-license"
    enable_kms_key_freeze  = true
  }

  override_data {
    target = module.kms[0].data.aws_kms_key.frozen_key_state
    values = { key_state = "Enabled" }
  }
}
