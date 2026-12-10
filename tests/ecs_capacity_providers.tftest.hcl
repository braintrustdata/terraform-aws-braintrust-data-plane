mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name = "bt-test"
  kms_key_arn     = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
}

run "no_capacity_providers_by_default" {
  command = plan
  module { source = "./modules/ecs" }

  assert {
    condition     = length(aws_ecs_cluster_capacity_providers.dataplane) == 0
    error_message = "Without capacity providers, the cluster must have no capacity provider association."
  }
}

run "associates_capacity_providers" {
  command = plan
  module { source = "./modules/ecs" }

  variables {
    capacity_providers = ["bt-test-brainstore-burst"]
  }

  assert {
    condition = (
      aws_ecs_cluster_capacity_providers.dataplane[0].capacity_providers == toset(["bt-test-brainstore-burst"]) &&
      length(aws_ecs_cluster_capacity_providers.dataplane[0].default_capacity_provider_strategy) == 0
    )
    error_message = "The cluster must associate the capacity providers without a default strategy, so the Fargate services are unaffected."
  }
}
