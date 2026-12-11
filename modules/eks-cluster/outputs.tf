output "arn" {
  value       = aws_eks_cluster.data_plane.arn
  description = "EKS cluster ARN."
}

output "name" {
  value       = aws_eks_cluster.data_plane.name
  description = "EKS cluster name."
}

output "security_group_id" {
  value       = aws_eks_cluster.data_plane.vpc_config[0].cluster_security_group_id
  description = "Security group used by EKS nodes."
}

output "services_autoscaling_group" {
  value       = aws_eks_node_group.nodes["services"].resources[0].autoscaling_groups[0].name
  description = "Services node group Auto Scaling group."
}

output "pod_identity_cluster_name" {
  value       = aws_eks_addon.platform["eks-pod-identity-agent"].cluster_name
  description = "Cluster name once the Pod Identity agent has been installed."
}
