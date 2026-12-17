mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_resource "aws_instance" {
    override_during = plan
    defaults        = { id = "i-0123456789abcdef0" }
  }
}
mock_provider "random" {}
mock_provider "http" { source = "./tests/mocks/http" }

variables {
  braintrust_org_name                   = "test-org"
  primary_org_name                      = "test-org"
  deployment_name                       = "bt-test"
  brainstore_license_key                = "test-license"
  enable_brainstore_inspection_instance = true
  enable_brainstore_ec2_ssm             = true
  brainstore_instance_count             = 0
  brainstore_fast_reader_instance_count = 0
  brainstore_writer_instance_count      = 0
}

run "inspection_with_managed_vpc" {
  command = plan
  assert {
    condition     = output.brainstore_inspection_instance_id == "i-0123456789abcdef0"
    error_message = "Session Manager requires the standalone instance ID."
  }
}

run "no_host_when_disabled" {
  command = plan
  variables { enable_brainstore_inspection_instance = false }
  assert {
    condition     = output.brainstore_inspection_instance_id == null
    error_message = "Disabling inspection must remove the temporary instance."
  }
}

run "reject_no_session_manager" {
  command = plan
  variables { enable_brainstore_ec2_ssm = false }
  expect_failures = [var.enable_brainstore_inspection_instance]
}

run "reject_burst_readers" {
  command = plan
  variables { enable_brainstore_burst_readers = true }
  expect_failures = [var.enable_brainstore_inspection_instance]
}
