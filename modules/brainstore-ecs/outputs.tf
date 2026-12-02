output "url" {
  description = "Internal URL of the fleet ALB, e.g. for BRAINSTORE_BURST_READER_URL."
  value       = "http://${aws_lb.brainstore.dns_name}:${local.container_port}"
  depends_on = [
    aws_vpc_security_group_ingress_rule.alb_ingress_from_authorized_security_groups,
    aws_vpc_security_group_ingress_rule.host_ingress_from_alb,
  ]
}

output "deployment_id" {
  description = "Changes with each service rollout. The service waits for steady state, so callers that depend on this run after the rollout."
  value       = "${aws_ecs_service.brainstore.id}:${aws_ecs_task_definition.brainstore.revision}"
}

output "cluster_name" {
  description = "Name of the fleet ECS cluster."
  value       = aws_ecs_cluster.this.name
}

output "service_name" {
  description = "Name of the fleet ECS service."
  value       = aws_ecs_service.brainstore.name
}

output "task_role_name" {
  description = "Name of the Brainstore task role, which has the fleet's data access. Attach account-level guardrails to it, as to the Brainstore EC2 role."
  value       = aws_iam_role.task.name
}

output "task_role_arn" {
  description = "ARN of the Brainstore task role."
  value       = aws_iam_role.task.arn
}

output "alb_security_group_id" {
  description = "Security group ID attached to the fleet ALB."
  value       = aws_security_group.alb.id
}

output "host_security_group_id" {
  description = "Security group ID attached to the fleet hosts."
  value       = aws_security_group.host.id
}
