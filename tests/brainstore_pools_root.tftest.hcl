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

run "pools_off_by_default" {
  command = plan

  assert {
    condition     = length(module.brainstore_pools) == 0
    error_message = "Dedicated compute must be off unless enable_brainstore_dedicated_compute is set."
  }
}

run "pools_on_with_ecs_api" {
  command = plan

  variables {
    enable_brainstore_dedicated_compute                 = true
    brainstore_dedicated_compute_max_instances_per_size = 16
  }

  override_data {
    target = module.brainstore_pools[0].data.http.pool_deployment_artifact
    values = {
      status_code   = 200
      response_body = "lambda/BrainstorePoolDeployment/versions/a1b2c3d4e5f6.zip"
    }
  }

  assert {
    condition     = length(module.brainstore_pools) == 1
    error_message = "enable_brainstore_dedicated_compute must create the pools module."
  }

  assert {
    condition     = module.brainstore_pools[0].billing_env_vars["BRAINSTORE_ECS_CLUSTER_NAME"] == "bt-test-dedicated-pools"
    error_message = "BillingCron must get the pools cluster."
  }
}

run "rejects_pools_with_brainstore_trust_override" {
  command = plan

  variables {
    enable_brainstore_dedicated_compute       = true
    override_brainstore_iam_role_trust_policy = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
  }

  expect_failures = [
    var.enable_brainstore_dedicated_compute,
  ]
}

run "pools_use_the_existing_vpc" {
  command = plan

  variables {
    enable_brainstore_dedicated_compute    = true
    brainstore_dedicated_compute_alb_count = 2
    create_vpc                             = false
    existing_vpc_id                        = "vpc-12345678"
    existing_private_subnet_1_id           = "subnet-11111111"
    existing_private_subnet_2_id           = "subnet-22222222"
    existing_private_subnet_3_id           = "subnet-33333333"
    existing_public_subnet_1_id            = "subnet-44444444"
  }

  override_data {
    target = module.brainstore_pools[0].data.http.pool_deployment_artifact
    values = {
      status_code   = 200
      response_body = "lambda/BrainstorePoolDeployment/versions/a1b2c3d4e5f6.zip"
    }
  }

  assert {
    condition = (
      length(module.brainstore_pools) == 1 &&
      length(module.main_vpc) == 0 &&
      local.main_vpc_id == "vpc-12345678" &&
      local.main_vpc_private_subnet_ids == ["subnet-11111111", "subnet-22222222", "subnet-33333333"]
    )
    error_message = "In an existing VPC, the pools must use the supplied VPC and private subnets."
  }
}

run "rejects_benchmark_runner_without_dedicated_compute" {
  command = plan

  variables {
    brainstore_benchmark_runner_image = "123456789012.dkr.ecr.us-east-1.amazonaws.com/benchmark-runner@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  }

  expect_failures = [var.brainstore_benchmark_runner_image]
}
