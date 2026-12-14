output "cluster_arn" {
  description = "ARN of the ECS cluster"
  value       = aws_ecs_cluster.dataplane.arn
}

output "cluster_id" {
  description = "ID of the ECS cluster"
  value       = aws_ecs_cluster.dataplane.id
}

output "cluster_name" {
  description = "Name of the ECS cluster"
  value       = aws_ecs_cluster.dataplane.name
}

output "capacity_provider_cluster_arn" {
  description = "ARN of the ECS cluster, available once capacity_providers are associated. Services that use those providers must take the cluster from here."
  value       = aws_ecs_cluster.dataplane.arn
  depends_on  = [aws_ecs_cluster_capacity_providers.dataplane]
}
