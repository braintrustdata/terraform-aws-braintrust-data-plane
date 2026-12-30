# Cover the Redis and Valkey engine choices, version defaults, and validation.
mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name             = "bt-test"
  vpc_id                      = "vpc-12345678"
  subnet_ids                  = ["subnet-11111111", "subnet-22222222", "subnet-33333333"]
  kms_key_arn                 = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000000"
  use_redis_replication_group = true
}

run "legacy_cluster_keeps_redis_defaults" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    use_redis_replication_group = false
  }

  assert {
    condition = (
      aws_elasticache_cluster.main[0].engine == "redis" &&
      aws_elasticache_cluster.main[0].engine_version == "7.0"
    )
    error_message = "The legacy cluster must keep the Redis 7.0 default so existing stacks see no engine change."
  }
}

run "replication_group_defaults_to_redis" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  assert {
    condition = (
      aws_elasticache_replication_group.main[0].engine == "redis" &&
      aws_elasticache_replication_group.main[0].engine_version == "7.0"
    )
    error_message = "Replication groups must default to Redis 7.0 so existing stacks see no engine change."
  }
}

run "valkey_replication_group_uses_explicit_version" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    redis_engine  = "valkey"
    redis_version = "8.2"
  }

  assert {
    condition = (
      aws_elasticache_replication_group.main[0].engine == "valkey" &&
      aws_elasticache_replication_group.main[0].engine_version == "8.2"
    )
    error_message = "Valkey replication groups must use the supplied Valkey version."
  }

  assert {
    condition = (
      tostring(aws_elasticache_replication_group.main[0].at_rest_encryption_enabled) == "true" &&
      tostring(aws_elasticache_replication_group.main[0].transit_encryption_enabled) == "true" &&
      aws_elasticache_replication_group.main[0].auth_token_update_strategy == "SET" &&
      aws_elasticache_replication_group.main[0].port == 6379
    )
    error_message = "Valkey must keep the replication group's encryption, AUTH, and port settings."
  }
}

# Callers that pass null must keep leaving engine_version to the provider, so a
# module upgrade never requests a different Redis version for their cache.
run "redis_null_version_passes_through" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    redis_version = null
  }

  assert {
    condition     = aws_elasticache_replication_group.main[0].engine == "redis"
    error_message = "A null version must not change the Redis engine."
  }
}

run "valkey_rejects_default_redis_version" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    redis_engine = "valkey"
  }

  expect_failures = [var.redis_version]
}

run "valkey_rejects_null_version" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    redis_engine  = "valkey"
    redis_version = null
  }

  expect_failures = [var.redis_version]
}

run "valkey_requires_replication_group" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    use_redis_replication_group = false
    redis_engine                = "valkey"
  }

  expect_failures = [var.redis_engine]
}

run "valkey_rejects_redis_version" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    redis_engine  = "valkey"
    redis_version = "7.0"
  }

  expect_failures = [var.redis_version]
}

run "rejects_unknown_engine" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    redis_engine = "memcached"
  }

  expect_failures = [var.redis_engine]
}
