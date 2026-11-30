output "cluster_name" {
  description = "Name of the dedicated pools ECS cluster, for BRAINSTORE_ECS_CLUSTER_NAME."
  value       = aws_ecs_cluster.pools.name
  # Pools need capacity providers before api-ts can place a service.
  depends_on = [aws_ecs_cluster_capacity_providers.pools]
}

output "cluster_arn" {
  description = "ARN of the dedicated pools ECS cluster."
  value       = aws_ecs_cluster.pools.arn
}

output "base_task_definitions" {
  description = "Base reader task definitions by size, as <family>:<revision>, for BRAINSTORE_ECS_BASE_TASK_DEFINITIONS."
  value       = local.base_task_definitions
}

output "base_task_definition_arns" {
  description = "Base reader task definition ARNs by size."
  value       = { for size, task_definition in aws_ecs_task_definition.brainstore_reader : size => task_definition.arn }
}

output "pool_listener_arns" {
  description = "Pools ALB listener ARNs, for BRAINSTORE_POOL_LISTENER_ARNS."
  value       = [for suffix in sort(tolist(local.pool_alb_suffixes)) : aws_lb_listener.pools[suffix].arn]
  depends_on = [
    aws_vpc_security_group_ingress_rule.pools_alb_ingress_from_authorized_security_groups,
    aws_vpc_security_group_ingress_rule.pool_host_ingress_from_pools_alb,
  ]
}

output "pools_alb_security_group_id" {
  description = "Security group ID attached to the pools ALB."
  value       = aws_security_group.pools_alb.id
}

output "pool_host_security_group_id" {
  description = "Security group ID attached to the pool hosts."
  value       = aws_security_group.pool_host.id
}

output "task_role_arn" {
  description = "ARN of the pool reader task role. api-ts passes it to ECS when it registers pool revisions."
  value       = aws_iam_role.task.arn
}

output "task_execution_role_arn" {
  description = "ARN of the pool reader task execution role. api-ts passes it to ECS when it registers pool revisions."
  value       = aws_iam_role.task_execution.arn
}

output "pool_host_asg_arns" {
  description = "Pool host ASG ARNs by size."
  value       = { for size, asg in aws_autoscaling_group.pool_host : size => asg.arn }
}

output "api_env_vars" {
  description = "Pool env vars for the ECS API services."
  value = merge(local.pool_env_vars, {
    BRAINSTORE_POOL_LISTENER_ARNS = join(",", [for suffix in sort(tolist(local.pool_alb_suffixes)) : aws_lb_listener.pools[suffix].arn])
    # Routes pool queries to pools. Shared readers stay on the EC2 ASGs.
    USE_ECS_BRAINSTORE_FOR_READERS = "true"
  })
  # Pools need capacity providers and an open path from the API to the pool ALB.
  depends_on = [
    aws_ecs_cluster_capacity_providers.pools,
    aws_vpc_security_group_ingress_rule.pools_alb_ingress_from_authorized_security_groups,
    aws_vpc_security_group_ingress_rule.pool_host_ingress_from_pools_alb,
    aws_iam_role_policy.api_pool_management,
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
