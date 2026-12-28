variable "deployment_name" {
  description = "Name of the Braintrust deployment."
  type        = string
}

variable "eks_cluster_arn" {
  description = "ARN of the existing EKS cluster with Pod Identity support."
  type        = string

  validation {
    condition     = can(regex("^arn:[^:]+:eks:[^:]+:[0-9]{12}:cluster/[^/]+$", var.eks_cluster_arn))
    error_message = "eks_cluster_arn must be an EKS cluster ARN."
  }
}

variable "namespace" {
  description = "Existing namespace of the Braintrust Helm release."
  type        = string
}

variable "gateway_service_account_name" {
  description = "Gateway service account name from the Braintrust Helm release."
  type        = string
  default     = "braintrust-ai-gateway"
}
