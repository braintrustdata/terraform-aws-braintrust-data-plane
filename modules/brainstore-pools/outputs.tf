output "api_env_vars" {
  description = "Pool env vars for the ECS API services."
  value = merge(local.pool_env_vars, {
    BRAINSTORE_POOL_LISTENER_ARNS = join(",", [for suffix in sort(tolist(local.pool_alb_suffixes)) : aws_lb_listener.pools[suffix].arn])
    # Routes pool queries to pools. Shared readers stay on the EC2 ASGs.
    USE_ECS_BRAINSTORE_FOR_READERS = "true"
  }, local.benchmark_env_vars)
  # Pools need capacity providers and an open path from the API to the pool ALB.
  # The API's pool permissions live in modules/iam; the root deployment gate waits for them.
  depends_on = [
    aws_ecs_cluster_capacity_providers.pools,
    aws_vpc_security_group_ingress_rule.pools_alb_ingress_from_authorized_security_groups,
    aws_vpc_security_group_ingress_rule.pool_host_ingress_from_pools_alb,
  ]
}

output "billing_env_vars" {
  description = "Pool env vars for BillingCron."
  value       = local.cluster_env_vars
}

output "sync_completion_id" {
  description = "Completion ID of the pool sync for these base revisions. The API waits for it."
  value       = aws_lambda_invocation.pool_sync_retry.id
}
