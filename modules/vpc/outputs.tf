output "vpc_id" {
  description = "ID of the VPC"
  value       = aws_vpc.vpc.id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC"
  value       = aws_vpc.vpc.cidr_block
}

output "public_subnet_1_id" {
  description = "ID of the public subnet"
  value       = aws_subnet.public_subnet_1.id
}

output "private_subnet_1_id" {
  description = "ID of private subnet 1"
  value       = aws_subnet.private_subnet_1.id
}

output "private_subnet_2_id" {
  description = "ID of private subnet 2"
  value       = aws_subnet.private_subnet_2.id
}

output "private_subnet_3_id" {
  description = "ID of private subnet 3"
  value       = aws_subnet.private_subnet_3.id
}

output "gateway_private_subnet_ids" {
  description = "Private Gateway subnet IDs, available after the KMS interface endpoint and its HTTPS ingress are ready."
  value = [
    aws_subnet.private_subnet_1.id,
    aws_subnet.private_subnet_2.id,
    aws_subnet.private_subnet_3.id,
  ]
  depends_on = [aws_vpc_endpoint.kms, aws_vpc_security_group_ingress_rule.kms_endpoint_https]
}

output "api_task_private_subnet_ids" {
  description = "Dedicated private subnet IDs for the ECS API task pools."
  value       = [for subnet in aws_subnet.api_task : subnet.id]
  depends_on  = [aws_route_table_association.api_task, aws_security_group.vpc_endpoints_tls]
}

output "private_route_table_id" {
  description = "ID of the private route table"
  value       = aws_route_table.private_route_table.id
}

output "public_route_table_id" {
  description = "ID of the public route table"
  value       = aws_route_table.public_route_table.id
}

output "default_security_group_id" {
  description = "The ID of the default security group that is automatically created for the VPC"
  value       = aws_vpc.vpc.default_security_group_id
}

output "flow_log_enabled" {
  description = "True when VPC Flow Logs are enabled for this VPC"
  value       = local.flow_log_enabled
}

output "flow_log_destination_arn" {
  description = "Resolved Flow Log destination ARN (caller-provided or module-managed). Null when Flow Logs are disabled."
  value       = local.flow_log_destination_arn
}

output "flow_log_id" {
  description = "ID of the VPC Flow Log, if enabled"
  value       = local.flow_log_enabled ? aws_flow_log.vpc[0].id : null
}

output "flow_log_s3_bucket_arn" {
  description = "ARN of the module-managed S3 bucket used for VPC Flow Logs, if created"
  value       = local.create_flow_log_bucket ? aws_s3_bucket.flow_log[0].arn : null
}

output "flow_log_cloudwatch_log_group_arn" {
  description = "ARN of the module-managed CloudWatch log group used for VPC Flow Logs, if created"
  value       = local.create_flow_log_log_group ? aws_cloudwatch_log_group.flow_log[0].arn : null
}

output "sandbox_private_subnet_ids" {
  description = "Dedicated Sandbox Service subnets, empty when disabled."
  value       = concat(aws_subnet.sandbox_private_subnet_1[*].id, aws_subnet.sandbox_private_subnet_2[*].id, aws_subnet.sandbox_private_subnet_3[*].id)
  depends_on = [
    aws_vpc_endpoint.s3,
    aws_route.private_route,
    aws_route_table_association.sandbox_private_subnet_1,
    aws_route_table_association.sandbox_private_subnet_2,
    aws_route_table_association.sandbox_private_subnet_3,
    aws_network_acl_association.sandbox,
    aws_network_acl_rule.sandbox_cluster_ingress,
    aws_network_acl_rule.sandbox_cluster_egress,
    aws_network_acl_rule.sandbox_runtime_ingress,
    aws_network_acl_rule.sandbox_proxy_egress,
    aws_network_acl_rule.sandbox_runtime_return_ingress,
    aws_network_acl_rule.sandbox_runtime_return_egress,
    aws_network_acl_rule.sandbox_runtime_discovery_ingress,
    aws_network_acl_rule.sandbox_private_ingress,
    aws_network_acl_rule.sandbox_private_egress,
    aws_network_acl_rule.sandbox_public_https,
    aws_network_acl_rule.sandbox_public_return,
  ]
}
