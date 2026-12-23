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
    condition     = length(module.brainstore_burst_readers) == 0 && length(local.brainstore_burst_reader_api_env_vars) == 0 && length(local.ecs_capacity_providers) == 0
    error_message = "Burst readers must be off unless enable_brainstore_burst_readers is set."
  }
}

run "burst_readers_on_with_ecs_api" {
  command = plan

  override_data {
    target = module.brainstore_pools[0].data.http.pool_deployment_artifact
    values = {
      status_code   = 200
      response_body = "lambda/BrainstorePoolDeployment/versions/a1b2c3d4e5f6.zip"
    }
  }

  variables {
    brainstore_writer_backlog_autoscaling = { max_capacity = 25 }
    enable_brainstore_dedicated_compute   = true

    enable_brainstore_burst_readers = true
    brainstore_version_override     = ""
  }

  assert {
    condition     = length(module.brainstore_burst_readers) == 1
    error_message = "enable_brainstore_burst_readers must create the burst reader fleet."
  }

  assert {
    condition     = local.ecs_backlog_namespace == "Braintrust/bt-test/ECSReaders"
    error_message = "Burst and dedicated readers must share a deployment-specific namespace."
  }

  assert {
    condition     = local.brainstore_version == jsondecode(file("./modules/brainstore-ec2/VERSIONS.json"))["brainstore"]
    error_message = "An empty brainstore_version_override must fall back to the release version, as on the Brainstore EC2 readers."
  }

  assert {
    condition     = length(local.brainstore_burst_reader_api_env_vars) == 1 && contains(keys(local.brainstore_burst_reader_api_env_vars), "BRAINSTORE_BURST_READER_URL")
    error_message = "The ECS API must get only BRAINSTORE_BURST_READER_URL."
  }

  assert {
    condition     = local.ecs_capacity_providers == tolist(["bt-test-brainstore-burst"])
    error_message = "The burst readers' capacity provider must be associated with the deployment's ECS cluster."
  }
}

run "rejects_burst_readers_with_brainstore_trust_override" {
  command = plan

  variables {
    enable_brainstore_burst_readers           = true
    override_brainstore_iam_role_trust_policy = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
  }

  expect_failures = [
    var.enable_brainstore_burst_readers,
  ]
}

run "burst_readers_on_awsvpc" {
  command = plan

  variables {
    enable_brainstore_burst_readers      = true
    brainstore_burst_reader_network_mode = "awsvpc"
  }

  assert {
    condition     = length(module.brainstore_burst_readers) == 1
    error_message = "The burst reader fleet must plan with awsvpc networking when no ECS backlog is reported."
  }
}

run "rejects_unknown_burst_reader_network_mode" {
  command = plan

  variables {
    enable_brainstore_burst_readers      = true
    brainstore_burst_reader_network_mode = "bridge"
  }

  expect_failures = [
    var.brainstore_burst_reader_network_mode,
  ]
}

run "burst_readers_in_existing_vpc" {
  command = plan

  variables {
    enable_brainstore_burst_readers = true
    create_vpc                      = false
    existing_vpc_id                 = "vpc-12345678"
    existing_private_subnet_1_id    = "subnet-11111111"
    existing_private_subnet_2_id    = "subnet-22222222"
    existing_private_subnet_3_id    = "subnet-33333333"
    existing_public_subnet_1_id     = "subnet-44444444"
  }

  assert {
    condition = (
      length(module.brainstore_burst_readers) == 1 &&
      length(module.main_vpc) == 0 &&
      local.main_vpc_id == "vpc-12345678" &&
      local.main_vpc_private_subnet_ids == ["subnet-11111111", "subnet-22222222", "subnet-33333333"]
    )
    error_message = "In an existing VPC, the burst reader fleet must use the supplied VPC and private subnets."
  }
}
