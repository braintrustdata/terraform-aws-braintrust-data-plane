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
  # Set so the API env vars don't depend on the CloudFront domain, which a plan
  # can't know yet.
  quarantine_proxy_url = "https://proxy.example.com/v1/proxy"
}

# Which API env vars exist also depends on these NLB DNS names.
override_resource {
  target          = module.brainstore[0].aws_lb.brainstore_writer[0]
  override_during = plan
  values = {
    dns_name = "writer.internal"
    arn      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/bt-test-bs-writer/4444444444444444"
  }
}
override_resource {
  target          = module.brainstore[0].aws_lb.brainstore_fast_reader[0]
  override_during = plan
  values = {
    dns_name = "fast-reader.internal"
    arn      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/bt-test-bs-fast-reader/5555555555555555"
  }
}
override_resource {
  target          = module.brainstore[0].aws_lb.brainstore_automation_writer[0]
  override_during = plan
  values = {
    dns_name = "automation-writer.internal"
    arn      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/bt-test-bs-automation/3333333333333333"
  }
}

run "ecs_readers_off_by_default" {
  command = plan

  assert {
    condition = (
      length(module.brainstore_ecs_readers) == 0 &&
      length(module.brainstore_ecs_fast_readers) == 0 &&
      length(local.brainstore_ecs_reader_api_env_vars) == 0 &&
      length(local.ecs_capacity_providers) == 0 &&
      local.ecs_backlog_namespace == null &&
      output.brainstore_ecs_reader_url == null &&
      output.brainstore_ecs_fast_reader_url == null
    )
    error_message = "The ECS readers must be off unless enabled."
  }

  assert {
    condition = alltrue([
      for env in values(module.api_ecs[0].service_env_vars) :
      !contains(keys(env), "BRAINSTORE_ECS_READER_URL") && !contains(keys(env), "BRAINSTORE_ECS_FAST_READER_URL")
    ])
    error_message = "The API must not get ECS reader URLs unless the readers are enabled."
  }
}

run "ecs_readers_on_with_burst_readers" {
  command = plan

  variables {
    brainstore_writer_backlog_autoscaling = { max_capacity = 25 }

    enable_brainstore_burst_readers          = true
    enable_brainstore_ecs_readers            = true
    brainstore_ecs_reader_instance_type      = "m7gd.8xlarge"
    enable_brainstore_ecs_fast_readers       = true
    brainstore_ecs_fast_reader_instance_type = "m7gd.4xlarge"
  }

  assert {
    condition     = length(module.brainstore_ecs_readers) == 1 && length(module.brainstore_ecs_fast_readers) == 1
    error_message = "The enable flags must create the ECS reader and fast reader fleets."
  }

  # The reader URLs come from the ALB DNS names, which a plan can't know yet.
  override_resource {
    target          = module.brainstore_ecs_readers[0].aws_lb.brainstore
    override_during = plan
    values = {
      dns_name = "reader.internal"
      arn      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/bt-test-bs-reader/1111111111111111"
    }
  }
  override_resource {
    target          = module.brainstore_ecs_fast_readers[0].aws_lb.brainstore
    override_during = plan
    values = {
      dns_name = "fast.internal"
      arn      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/bt-test-bs-fast/2222222222222222"
    }
  }

  assert {
    condition = tomap(local.brainstore_ecs_reader_api_env_vars) == tomap({
      BRAINSTORE_ECS_READER_URL      = "http://reader.internal:4000"
      BRAINSTORE_ECS_FAST_READER_URL = "http://fast.internal:4000"
    })
    error_message = "The ECS API must get each fleet's own ALB URL and nothing else."
  }

  assert {
    condition = alltrue([
      for env in values(module.api_ecs[0].service_env_vars) :
      lookup(env, "BRAINSTORE_ECS_READER_URL", null) == "http://reader.internal:4000" &&
      lookup(env, "BRAINSTORE_ECS_FAST_READER_URL", null) == "http://fast.internal:4000"
    ])
    error_message = "Every API ECS container must get both ECS reader URLs."
  }

  assert {
    condition     = local.ecs_capacity_providers == tolist(["bt-test-brainstore-burst", "bt-test-brainstore-reader", "bt-test-brainstore-fast"])
    error_message = "Every ECS fleet's capacity provider must be associated with the deployment's ECS cluster."
  }

  assert {
    condition     = local.ecs_backlog_namespace == "Braintrust/bt-test/ECSReaders"
    error_message = "The ECS readers must report backlog like the burst readers."
  }
}

run "ecs_readers_without_burst_readers" {
  command = plan

  variables {
    enable_brainstore_ecs_readers       = true
    brainstore_ecs_reader_instance_type = "m7gd.8xlarge"
  }

  assert {
    condition = (
      length(module.brainstore_burst_readers) == 0 &&
      length(module.brainstore_ecs_fast_readers) == 0 &&
      length(local.brainstore_ecs_reader_api_env_vars) == 1 &&
      contains(keys(local.brainstore_ecs_reader_api_env_vars), "BRAINSTORE_ECS_READER_URL") &&
      length(local.ecs_capacity_providers) == 1 &&
      contains(local.ecs_capacity_providers, "bt-test-brainstore-reader")
    )
    error_message = "The ECS readers must work on their own."
  }
}

run "rejects_ecs_readers_without_instance_type" {
  command = plan

  variables {
    enable_brainstore_ecs_readers = true
  }

  expect_failures = [
    var.enable_brainstore_ecs_readers,
  ]
}

run "rejects_ecs_fast_readers_without_ec2_fast_readers" {
  command = plan

  variables {
    enable_brainstore_ecs_fast_readers       = true
    brainstore_ecs_fast_reader_instance_type = "m7gd.4xlarge"
    brainstore_fast_reader_instance_count    = 0
  }

  expect_failures = [
    var.enable_brainstore_ecs_fast_readers,
  ]
}

run "rejects_ecs_readers_with_brainstore_trust_override" {
  command = plan

  variables {
    enable_brainstore_ecs_readers             = true
    brainstore_ecs_reader_instance_type       = "m7gd.8xlarge"
    override_brainstore_iam_role_trust_policy = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
  }

  expect_failures = [
    var.enable_brainstore_ecs_readers,
  ]
}
