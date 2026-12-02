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

run "burst_readers_off_by_default" {
  command = plan

  assert {
    condition     = length(module.brainstore_burst_readers) == 0 && length(local.brainstore_burst_reader_api_env_vars) == 0
    error_message = "Burst readers must be off unless enable_brainstore_burst_readers is set."
  }
}

run "burst_readers_on_with_ecs_api" {
  command = plan

  variables {
    enable_brainstore_burst_readers = true
  }

  assert {
    condition     = length(module.brainstore_burst_readers) == 1
    error_message = "enable_brainstore_burst_readers must create the burst reader fleet."
  }

  assert {
    condition     = length(local.brainstore_burst_reader_api_env_vars) == 1 && contains(keys(local.brainstore_burst_reader_api_env_vars), "BRAINSTORE_BURST_READER_URL")
    error_message = "The ECS API must get only BRAINSTORE_BURST_READER_URL."
  }
}
