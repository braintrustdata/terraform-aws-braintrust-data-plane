output "redis_endpoint" {
  value = var.create_redis ? (
    local.create_legacy_redis_cluster ? aws_elasticache_cluster.main[0].cache_nodes[0].address : aws_elasticache_replication_group.main[0].primary_endpoint_address
  ) : var.existing_redis_host
}

output "redis_port" {
  value = var.create_redis ? (
    local.create_legacy_redis_cluster ? aws_elasticache_cluster.main[0].cache_nodes[0].port : aws_elasticache_replication_group.main[0].port
  ) : var.existing_redis_port
  description = "Redis port. The existing endpoint's port when create_redis is false."
}

output "redis_arn" {
  value = var.create_redis ? (
    local.create_legacy_redis_cluster ? aws_elasticache_cluster.main[0].arn : aws_elasticache_replication_group.main[0].arn
  ) : null
  description = "ARN of the module Redis cluster or replication group, or null when create_redis is false."
}

output "monitoring_target" {
  description = "ElastiCache target identifiers for CloudWatch monitoring. Both IDs are null when create_redis is false."
  value = var.create_redis ? {
    cache_cluster_id = local.create_legacy_redis_cluster ? aws_elasticache_cluster.main[0].cluster_id : one(aws_elasticache_replication_group.main[0].member_clusters)
    cache_node_id    = "0001"
    } : {
    cache_cluster_id = null
    cache_node_id    = null
  }
}

output "redis_security_group_id" {
  value       = var.create_redis ? local.elasticache_security_group_ids[0] : null
  description = "ID of the module Redis security group, or null when create_redis is false. This module does not manage an existing Redis security group."
}

output "redis_url_secret_arn" {
  value       = aws_secretsmanager_secret.redis_url.arn
  description = "ARN of the secret containing the fully-rendered Redis URL (rediss:// scheme and auth token when a replication group is used). Safe for IAM and GetSecretValue. Callers that need the value to exist should also reference redis_url_secret_version_id."
}

output "redis_url_secret_version_id" {
  value       = aws_secretsmanager_secret_version.redis_url.version_id
  description = "Secrets Manager version id for the Redis URL secret. Pin ECS secrets valueFrom and Brainstore/bastion fetches to this so secret content changes force rollouts."
}

output "redis_auth_token" {
  value       = local.redis_auth_token
  sensitive   = true
  description = "Redis auth token, or null when using the legacy cluster. Used to configure Lambdas that must render the URL inline."
}
