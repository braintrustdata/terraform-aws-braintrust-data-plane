variable "existing_eks_cluster_arn" {
  description = "ARN of the existing EKS cluster. Set it after provisioning the cluster to bind workload identities and provision Gateway signing."
  type        = string
  default     = null

  validation {
    condition     = var.existing_eks_cluster_arn == null || can(regex("^arn:[^:]+:eks:[^:]+:[0-9]{12}:cluster/[^/]+$", var.existing_eks_cluster_arn))
    error_message = "existing_eks_cluster_arn must be an EKS cluster ARN when set."
  }
}

variable "eks_namespace" {
  description = "Existing Braintrust Helm release namespace. Defaults to braintrust when the cluster ARN is set."
  type        = string
  default     = null
}

variable "eks_kubeconfig_path" {
  description = "Path to the kubeconfig for this EKS cluster. Keep it configured while removing the Gateway signing resources."
  type        = string
  default     = null

  validation {
    condition     = var.existing_eks_cluster_arn == null || try(trimspace(var.eks_kubeconfig_path) != "", false)
    error_message = "Set eks_kubeconfig_path to this cluster's kubeconfig when existing_eks_cluster_arn is set."
  }
}
