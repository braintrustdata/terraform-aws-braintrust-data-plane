# Negative tests for known-invalid variable combinations.
# These should fail variable validation, not plan evaluation.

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

run "rejects_whitespace_quarantine_proxy_url" {
  command = plan

  variables {
    quarantine_proxy_url = "   "
  }

  expect_failures = [
    var.quarantine_proxy_url,
  ]
}

run "rejects_brainstore_dedicated_compute_with_external_eks" {
  command = plan

  variables {
    use_deployment_mode_external_eks    = true
    enable_eks_pod_identity             = true
    enable_brainstore_dedicated_compute = true
  }

  expect_failures = [
    var.enable_brainstore_dedicated_compute,
  ]
}

run "rejects_brainstore_burst_readers_with_external_eks" {
  command = plan

  variables {
    use_deployment_mode_external_eks = true
    enable_eks_pod_identity          = true
    enable_brainstore_burst_readers  = true
  }

  expect_failures = [
    var.enable_brainstore_burst_readers,
  ]
}

run "rejects_external_brainstore_bucket_without_arn" {
  command = plan

  variables {
    create_brainstore_s3_bucket       = false
    existing_brainstore_s3_bucket_arn = null
  }

  expect_failures = [
    var.existing_brainstore_s3_bucket_arn,
  ]
}

run "rejects_external_brainstore_arn_when_module_owned" {
  command = plan

  variables {
    create_brainstore_s3_bucket       = true
    existing_brainstore_s3_bucket_arn = "arn:aws:s3:::some-external-bucket"
  }

  expect_failures = [
    var.existing_brainstore_s3_bucket_arn,
  ]
}

run "rejects_external_brainstore_kms_key_without_arn" {
  command = plan

  variables {
    existing_brainstore_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
  }

  expect_failures = [
    var.existing_brainstore_s3_bucket_kms_key_arn,
  ]
}

run "rejects_invalid_flow_log_traffic_type" {
  command = plan

  variables {
    main_vpc_flow_log = {
      enabled      = true
      traffic_type = "DENIED"
    }
  }

  expect_failures = [
    var.main_vpc_flow_log,
  ]
}

run "rejects_checkpoint_kms_without_bucket" {
  command = plan

  variables {
    existing_sandbox_filesystems_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/checkpoint-key"
  }

  expect_failures = [
    var.existing_sandbox_filesystems_bucket_kms_key_arn,
  ]
}

run "rejects_existing_checkpoint_bucket_without_sandbox_service" {
  command = plan

  variables {
    existing_sandbox_filesystems_bucket_arn = "arn:aws:s3:::existing-sandbox-checkpoints"
  }

  expect_failures = [
    var.existing_sandbox_filesystems_bucket_arn,
  ]
}

run "rejects_invalid_cloudwatch_retention" {
  command = plan

  variables {
    main_vpc_flow_log = {
      enabled           = true
      destination_type  = "cloud-watch-logs"
      retention_in_days = 45
    }
  }

  expect_failures = [
    var.main_vpc_flow_log,
  ]
}

run "rejects_existing_redis_without_host" {
  command = plan

  variables {
    create_redis        = false
    existing_redis_host = null
    existing_redis_port = 6379
  }

  expect_failures = [
    var.existing_redis_host,
  ]
}

run "rejects_existing_redis_host_when_module_creates_redis" {
  command = plan

  variables {
    create_redis        = true
    existing_redis_host = "redis.example.internal"
  }

  expect_failures = [
    var.existing_redis_host,
  ]
}

run "rejects_existing_redis_port_when_module_creates_redis" {
  command = plan

  variables {
    create_redis        = true
    existing_redis_port = 6379
  }

  expect_failures = [
    var.existing_redis_port,
  ]
}

run "rejects_replication_group_with_existing_redis" {
  command = plan

  variables {
    create_redis                = false
    existing_redis_host         = "redis.example.internal"
    existing_redis_port         = 6379
    use_redis_replication_group = true
  }

  expect_failures = [
    var.use_redis_replication_group,
  ]
}

run "rejects_subnet_group_with_existing_redis" {
  command = plan

  variables {
    create_redis                           = false
    existing_redis_host                    = "redis.example.internal"
    existing_redis_port                    = 6379
    existing_elasticache_subnet_group_name = "shared-redis-subnets"
  }

  expect_failures = [
    var.existing_elasticache_subnet_group_name,
  ]
}
