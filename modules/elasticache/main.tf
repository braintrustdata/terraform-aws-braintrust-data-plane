locals {
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
  elasticache_security_group_ids = length(var.custom_security_group_ids) > 0 ? var.custom_security_group_ids : [aws_security_group.elasticache[0].id]

  create_redis_replication_group = var.use_redis_replication_group
  create_legacy_redis_cluster    = !var.use_redis_replication_group

  # Redis keeps its long-standing default. Valkey starts on a current release
  # because Redis OSS version strings are not valid Valkey versions.
  default_redis_engine_versions = {
    redis  = "7.0"
    valkey = "8.2"
  }
  redis_engine_version = coalesce(var.redis_version, local.default_redis_engine_versions[var.redis_engine])

  legacy_redis_endpoint = try(
    "redis://${aws_elasticache_cluster.main[0].cache_nodes[0].address}:${aws_elasticache_cluster.main[0].cache_nodes[0].port}",
    null
  )
  replication_group_endpoint = try(
    "rediss://:${local.redis_auth_token}@${aws_elasticache_replication_group.main[0].primary_endpoint_address}:${aws_elasticache_replication_group.main[0].port}",
    null
  )

  redis_auth_token              = local.create_redis_replication_group ? aws_secretsmanager_secret_version.auth_token[0].secret_string : null
  redis_url                     = local.create_legacy_redis_cluster ? local.legacy_redis_endpoint : local.replication_group_endpoint
  elasticache_subnet_group_name = var.existing_elasticache_subnet_group_name == null ? aws_elasticache_subnet_group.main[0].name : var.existing_elasticache_subnet_group_name
}

resource "aws_elasticache_subnet_group" "main" {
  count = var.existing_elasticache_subnet_group_name == null ? 1 : 0

  name        = "${var.deployment_name}-elasticache-subnet-group"
  description = "Subnet group for Braintrust elasticache"
  subnet_ids  = var.subnet_ids
  tags        = local.common_tags
}

resource "aws_elasticache_cluster" "main" {
  count = local.create_legacy_redis_cluster ? 1 : 0

  cluster_id         = "${var.deployment_name}-redis"
  engine             = "redis"
  node_type          = var.redis_instance_type
  num_cache_nodes    = 1
  engine_version     = local.redis_engine_version
  subnet_group_name  = local.elasticache_subnet_group_name
  security_group_ids = local.elasticache_security_group_ids
  apply_immediately  = var.apply_immediately
  tags               = local.common_tags
}

resource "aws_elasticache_replication_group" "main" {
  count = local.create_redis_replication_group ? 1 : 0

  replication_group_id = "${var.deployment_name}-redis-rg"
  description          = "${var.deployment_name} redis"

  engine            = var.redis_engine
  engine_version    = local.redis_engine_version
  node_type         = var.redis_instance_type
  apply_immediately = var.apply_immediately

  num_cache_clusters = 1
  port               = 6379

  subnet_group_name  = local.elasticache_subnet_group_name
  security_group_ids = local.elasticache_security_group_ids

  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  transit_encryption_mode    = "required"
  kms_key_id                 = var.kms_key_arn
  auth_token                 = local.redis_auth_token
  auth_token_update_strategy = "SET"

  tags = local.common_tags
}

data "aws_secretsmanager_random_password" "auth_token" {
  count = local.create_redis_replication_group ? 1 : 0

  password_length     = 32
  exclude_characters  = "\"'@/\\\\"
  exclude_punctuation = true
}

resource "aws_secretsmanager_secret_version" "auth_token" {
  count = local.create_redis_replication_group ? 1 : 0

  secret_id     = aws_secretsmanager_secret.auth_token[0].id
  secret_string = data.aws_secretsmanager_random_password.auth_token[0].random_password

  lifecycle {
    ignore_changes = [secret_string]
  }
}

resource "aws_secretsmanager_secret" "auth_token" {
  count = local.create_redis_replication_group ? 1 : 0

  name_prefix = "${var.deployment_name}/RedisAuthToken-"
  description = "Auth token for the Redis Elasticache replication group"
  kms_key_id  = var.kms_key_arn

  lifecycle {
    ignore_changes = [name, name_prefix]
  }

  tags = local.common_tags
}

resource "aws_secretsmanager_secret" "redis_url" {
  name_prefix = "${var.deployment_name}/RedisUrl-"
  description = "Redis URL for the Braintrust Redis cluster"
  kms_key_id  = var.kms_key_arn
  tags        = local.common_tags
}

resource "aws_secretsmanager_secret_version" "redis_url" {
  secret_id     = aws_secretsmanager_secret.redis_url.id
  secret_string = local.redis_url
}

#------------------------------------------------------------------------------
# Security groups
#------------------------------------------------------------------------------
resource "aws_security_group" "elasticache" {
  count  = length(var.custom_security_group_ids) == 0 ? 1 : 0
  name   = "${var.deployment_name}-elasticache"
  vpc_id = var.vpc_id
  tags   = merge({ "Name" = "${var.deployment_name}-elasticache" }, local.common_tags)
}

resource "aws_vpc_security_group_ingress_rule" "elasticache_allow_ingress_from_authorized_security_groups" {
  for_each = length(var.custom_security_group_ids) == 0 ? var.authorized_security_groups : {}

  from_port                    = 6379
  to_port                      = 6379
  ip_protocol                  = "tcp"
  referenced_security_group_id = each.value
  description                  = "Allow TCP/6379 (Redis) inbound to Elasticache from ${each.key}."

  security_group_id = aws_security_group.elasticache[0].id
  tags              = local.common_tags
}

# Baseline clients must not wait for the Loop task security group to exist.
resource "aws_vpc_security_group_ingress_rule" "elasticache_allow_ingress_from_loop_runtime_security_groups" {
  for_each = length(var.custom_security_group_ids) == 0 ? var.loop_runtime_security_groups : {}

  from_port                    = 6379
  to_port                      = 6379
  ip_protocol                  = "tcp"
  referenced_security_group_id = each.value
  description                  = "Allow TCP/6379 (Redis) inbound to Elasticache from ${each.key}."

  security_group_id = aws_security_group.elasticache[0].id
  tags              = local.common_tags
}
