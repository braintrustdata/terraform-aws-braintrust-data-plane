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

output "task_role_name" {
  description = "Name of the Brainstore task role, which has the fleet's data access. Attach account-level guardrails to it, as to the Brainstore EC2 role."
  value       = aws_iam_role.task.name
}

output "capacity_provider_name" {
  description = "Name of the fleet's capacity provider. Associate it with the ECS cluster before passing ecs_cluster_arn."
  value       = aws_ecs_capacity_provider.host.name
}
