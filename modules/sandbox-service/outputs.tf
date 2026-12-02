output "endpoint" {
  description = "Private mTLS Sandbox Service discovery URL."
  value       = "https://${local.hostname}:9400"
}

output "client_tls_secret_arn" {
  description = "Client TLS bundle ARN, available after the release has been installed."
  value       = jsondecode(aws_lambda_invocation.tls.result).client_tls_secret_arn
  # Loop must not read the bundle before the chart that trusts it is installed.
  depends_on = [aws_lambda_invocation.release]
}

output "worker_security_group_id" {
  description = "Sandbox worker security group; destinations own inbound authorizations."
  value       = aws_security_group.workers.id
}

output "system_security_group_id" {
  description = "System node and installer security group for caller-managed private endpoint authorizations."
  value       = aws_security_group.system.id
}

output "cluster_name" {
  description = "Private Sandbox Service EKS cluster name."
  value       = aws_eks_cluster.sandbox.name
}

output "worker_node_group_name" {
  description = "Current Terraform-managed worker pool."
  value       = aws_eks_node_group.workers.node_group_name
}

output "sandbox_image" {
  description = "Sandbox Service guest image pinned with the chart and service release."
  value       = local.versions["sandbox-image"]
}

output "chart_object_arn" {
  description = "Pinned chart object for S3 endpoint policies, available before the cluster is created."
  value       = "arn:${data.aws_partition.current.partition}:s3:::${local.release_chart[0]}/${local.versions["chart-key"]}"
}

output "private_subnet_ids" {
  description = "Dedicated Sandbox Service subnet IDs."
  value       = var.private_subnet_ids
}

output "kubernetes_api_url" {
  description = "Private Kubernetes discovery configuration for Loop Runtime."
  value       = aws_eks_cluster.sandbox.endpoint
}

output "kubernetes_ca" {
  description = "Private Kubernetes discovery configuration for Loop Runtime."
  value       = aws_eks_cluster.sandbox.certificate_authority[0].data
}
