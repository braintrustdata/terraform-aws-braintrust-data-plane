# Root redis_engine input reaches the ElastiCache module and rejects Valkey on
# the legacy cluster.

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

# Module outputs are unknown at plan time; a clean plan proves the root
# validation accepts Valkey with a replication group. The elasticache module
# tests cover the resulting engine and version.
run "accepts_valkey_with_replication_group" {
  command = plan

  variables {
    use_redis_replication_group = true
    redis_engine                = "valkey"
    redis_version               = "8.2"
  }
}

run "rejects_valkey_without_replication_group" {
  command = plan

  variables {
    use_redis_replication_group = false
    redis_engine                = "valkey"
  }

  expect_failures = [var.redis_engine]
}
