# Plan-mode smoke test for the default (non-external-EKS) deployment.
#
# Primary signal: plan succeeds. Asserts only lock the module count matrix.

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
  enable_quarantine_vpc  = true
}

run "default_plans" {
  command = plan

  assert {
    condition     = length(module.services) == 1
    error_message = "default mode should create the services module"
  }

  assert {
    condition     = length(module.api_ecs) == 1
    error_message = "default mode should create the api_ecs module"
  }

  assert {
    condition     = length(module.ingress) == 1
    error_message = "default mode should create the ingress module"
  }

  assert {
    condition     = length(module.brainstore) == 1
    error_message = "default mode should create the brainstore module"
  }

  assert {
    condition     = length(module.brainstore_deployment) == 1 && toset([for fleet in module.brainstore[0].deployment_fleets : fleet.role]) == toset(["reader", "fast-reader"])
    error_message = "The default rollout gate must include only the reader and fast-reader fleets."
  }

  assert {
    condition     = length(module.main_vpc[0].api_task_private_subnet_ids) == 0
    error_message = "The default main VPC must not provision dedicated API task subnets."
  }

  assert {
    condition     = module.main_vpc[0].flow_log_id == null
    error_message = "VPC Flow Logs should be disabled by default"
  }

  assert {
    condition     = module.quarantine_vpc[0].flow_log_id == null
    error_message = "quarantine VPC Flow Logs should be disabled by default"
  }
}

run "reader_only_plans" {
  command = plan
  variables {
    brainstore_writer_instance_count      = 0
    brainstore_fast_reader_instance_count = 0
  }
  assert {
    condition     = length(module.brainstore[0].deployment_fleets) == 1 && module.brainstore[0].deployment_fleets[0].role == "reader"
    error_message = "A disabled fast-reader fleet must leave only reader in the rollout request."
  }
}

run "writer_without_fast_reader_plans" {
  command = plan
  variables {
    brainstore_fast_reader_instance_count = 0
  }
  assert {
    condition     = length(module.brainstore[0].deployment_fleets) == 1 && module.brainstore[0].deployment_fleets[0].role == "reader"
    error_message = "An enabled writer without fast readers must not be included in the rollout gate."
  }
}

run "api_task_secondary_cidr_reaches_managed_vpc" {
  command = plan
  variables {
    vpc_api_task_secondary_cidr = "10.176.0.0/19"
  }

  assert {
    condition     = length(module.main_vpc[0].api_task_private_subnet_ids) == 3
    error_message = "Configuring a secondary CIDR must create three dedicated API task subnets."
  }
}
