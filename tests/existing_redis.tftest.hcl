# Plan-mode tests for module-owned Redis and a caller-provided Redis endpoint.
#
# Primary signal: plan succeeds in both modes. Asserts lock the default, the
# existing-endpoint URL, and that existing mode plans no ElastiCache resources.

mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_resource "aws_elasticache_cluster" {
    defaults = {
      cache_nodes = [{ id = "0001", address = "managed.cache.internal", port = 6379, availability_zone = "us-east-1a" }]
      arn         = "arn:aws:elasticache:us-east-1:123456789012:cluster:bt-test-redis"
      cluster_id  = "bt-test-redis"
    }
  }

  mock_resource "aws_secretsmanager_secret" {
    defaults = {
      arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/RedisUrl-AbCdEf"
    }
  }

  mock_resource "aws_secretsmanager_secret_version" {
    defaults = {
      version_id = "11111111-1111-1111-1111-111111111111"
    }
  }
}

mock_provider "http" {
  source = "./tests/mocks/http"
}

# Module-owned Redis is the default and must stay that way for existing stacks.
run "module_owned_is_default" {
  command = plan

  variables {
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    deployment_name        = "bt-test"
    brainstore_license_key = "test-license"
  }

  assert {
    condition     = var.create_redis == true
    error_message = "create_redis must default to true (module-owned Redis)."
  }

  assert {
    condition     = var.existing_redis_host == null && var.existing_redis_port == null
    error_message = "existing_redis_host and existing_redis_port must default to null."
  }
}

# Existing endpoint: no ElastiCache resources, and clients still get redis://host:port.
run "existing_redis_endpoint" {
  command = plan

  variables {
    braintrust_org_name    = "test-org"
    primary_org_name       = "test-org"
    deployment_name        = "bt-test"
    brainstore_license_key = "test-license"
    create_redis           = false
    existing_redis_host    = "redis.example.internal"
    existing_redis_port    = 6379
  }

  assert {
    condition = (
      output.redis_arn == null &&
      output.redis_security_group_id == null &&
      module.redis.redis_endpoint == "redis.example.internal" &&
      module.redis.redis_port == 6379 &&
      module.redis.redis_arn == null &&
      module.redis.redis_security_group_id == null &&
      nonsensitive(module.services[0].automation_cron_redis_url) == "redis://redis.example.internal:6379"
    )
    error_message = "An existing Redis endpoint must publish the host and port, leave the cluster ARN and security group null, and set automation cron REDIS_URL to redis://redis.example.internal:6379."
  }

  assert {
    condition = (
      output.monitoring_contract.elasticache.cache_cluster_id == null &&
      output.monitoring_contract.elasticache.cache_node_id == null
    )
    error_message = "The CloudWatch companion reads both ElastiCache IDs even when alarms are disabled. Keep both fields present and null."
  }
}

run "existing_redis_creates_no_elasticache" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    deployment_name             = "bt-test"
    vpc_id                      = "vpc-0123456789abcdef0"
    subnet_ids                  = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"]
    kms_key_arn                 = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000000"
    create_redis                = false
    existing_redis_host         = "redis.example.internal"
    existing_redis_port         = 6379
    use_redis_replication_group = false
    authorized_security_groups = {
      API = "sg-0123456789abcdef0"
    }
    loop_runtime_security_groups = {
      "Loop Runtime" = "sg-0123456789abcdef1"
    }
  }

  assert {
    condition = (
      length(aws_elasticache_cluster.main) == 0 &&
      length(aws_elasticache_replication_group.main) == 0 &&
      length(aws_elasticache_subnet_group.main) == 0 &&
      length(aws_security_group.elasticache) == 0 &&
      length(aws_vpc_security_group_ingress_rule.elasticache_allow_ingress_from_authorized_security_groups) == 0 &&
      length(aws_vpc_security_group_ingress_rule.elasticache_allow_ingress_from_loop_runtime_security_groups) == 0 &&
      aws_secretsmanager_secret_version.redis_url.secret_string == "redis://redis.example.internal:6379" &&
      output.redis_endpoint == "redis.example.internal" &&
      output.redis_port == 6379 &&
      output.redis_arn == null &&
      output.redis_security_group_id == null &&
      output.monitoring_target.cache_cluster_id == null &&
      output.monitoring_target.cache_node_id == null
    )
    error_message = "create_redis false must store redis://redis.example.internal:6379 and create no ElastiCache resources."
  }
}

run "managed_redis_url_uses_cluster_endpoint" {
  # Apply so the mock cluster endpoint is known. A plan leaves the URL unknown
  # because the node address is computed.
  command = apply

  module {
    source = "./modules/elasticache"
  }

  variables {
    deployment_name             = "bt-test"
    vpc_id                      = "vpc-0123456789abcdef0"
    subnet_ids                  = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"]
    kms_key_arn                 = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000000"
    create_redis                = true
    use_redis_replication_group = false
  }

  assert {
    condition = (
      length(aws_elasticache_cluster.main) == 1 &&
      length(aws_elasticache_replication_group.main) == 0 &&
      length(aws_security_group.elasticache) == 1 &&
      nonsensitive(aws_secretsmanager_secret_version.redis_url.secret_string) == "redis://${aws_elasticache_cluster.main[0].cache_nodes[0].address}:${aws_elasticache_cluster.main[0].cache_nodes[0].port}"
    )
    error_message = "Module-owned Redis must keep the Redis URL secret equal to the legacy cluster endpoint."
  }

  assert {
    condition = (
      output.monitoring_target.cache_cluster_id == aws_elasticache_cluster.main[0].cluster_id &&
      output.monitoring_target.cache_node_id == "0001"
    )
    error_message = "Managed Redis must publish the cluster and node IDs for CloudWatch."
  }
}

run "gateway_omits_redis_ingress_without_security_group" {
  command = plan

  module {
    source = "./modules/gateway-ecs"
  }

  variables {
    usage_signing_key                     = { arn = "arn:aws:kms:us-east-1:123456789012:key/usage-signer" }
    deployment_name                       = "bt-test"
    kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/test"
    task_execution_role_arn               = "arn:aws:iam::123456789012:role/bt-test-gateway-task-exec"
    task_role_arn                         = "arn:aws:iam::123456789012:role/bt-test-gateway-task"
    vpc_id                                = "vpc-0123456789abcdef0"
    private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    ecs_cluster_arn                       = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                      = "bt-test"
    container_image                       = "123456789012.dkr.ecr.us-east-1.amazonaws.com/gateway:test"
    target_group_arn                      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/gateway/1234567890123456"
    alb_security_group_id                 = "sg-0123456789abcdef2"
    gateway_http_listener_arn             = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/gateway/1234567890123456/1234567890123456"
    gateway_url                           = "http://gateway.internal"
    redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    redis_port                            = 6379
    redis_security_group_id               = null
    manage_redis_ingress                  = false
    brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.cache_allow_ingress_from_gateway_tasks) == 0
    error_message = "A null Redis security group must omit the gateway ingress rule."
  }
}

run "gateway_keeps_redis_ingress_for_module_redis" {
  command = plan

  module {
    source = "./modules/gateway-ecs"
  }

  variables {
    usage_signing_key                     = { arn = "arn:aws:kms:us-east-1:123456789012:key/usage-signer" }
    deployment_name                       = "bt-test"
    kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/test"
    task_execution_role_arn               = "arn:aws:iam::123456789012:role/bt-test-gateway-task-exec"
    task_role_arn                         = "arn:aws:iam::123456789012:role/bt-test-gateway-task"
    vpc_id                                = "vpc-0123456789abcdef0"
    private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    ecs_cluster_arn                       = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                      = "bt-test"
    container_image                       = "123456789012.dkr.ecr.us-east-1.amazonaws.com/gateway:test"
    target_group_arn                      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/gateway/1234567890123456"
    alb_security_group_id                 = "sg-0123456789abcdef2"
    gateway_http_listener_arn             = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/gateway/1234567890123456/1234567890123456"
    gateway_url                           = "http://gateway.internal"
    redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    redis_port                            = 6379
    redis_security_group_id               = "sg-0123456789abcdef1"
    brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  }

  assert {
    condition = (
      length(aws_vpc_security_group_ingress_rule.cache_allow_ingress_from_gateway_tasks) == 1 &&
      aws_vpc_security_group_ingress_rule.cache_allow_ingress_from_gateway_tasks[0].security_group_id == "sg-0123456789abcdef1"
    )
    error_message = "Module-owned Redis must keep the gateway ingress rule on the Redis security group."
  }
}

run "rejects_custom_security_groups_with_existing_redis" {
  command = plan

  module {
    source = "./modules/elasticache"
  }

  variables {
    deployment_name             = "bt-test"
    vpc_id                      = "vpc-0123456789abcdef0"
    subnet_ids                  = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    kms_key_arn                 = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-4000-8000-000000000000"
    create_redis                = false
    existing_redis_host         = "redis.example.internal"
    existing_redis_port         = 6379
    use_redis_replication_group = false
    custom_security_group_ids   = ["sg-0123456789abcdef0"]
  }

  expect_failures = [
    var.custom_security_group_ids,
  ]
}
