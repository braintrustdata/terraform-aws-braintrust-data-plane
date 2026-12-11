variable "region" {
  type        = string
  description = "AWS region for the data plane."
}

variable "deployment_name" {
  type        = string
  description = "Unique deployment name."
}

variable "braintrust_org_name" {
  type        = string
  description = "Braintrust organization name."
}

variable "kubernetes_admin_role_arn" {
  type        = string
  description = "ARN of the IAM role that applies the app stack."
}

variable "kubernetes_api_authorized_security_groups" {
  type        = map(string)
  description = "Named security groups for Terraform runners that reach the private EKS API."
  default     = {}
}

variable "quarantine_proxy_url" {
  type        = string
  description = "HTTPS gateway proxy URL reachable from the Quarantine VPC. Leave null to deploy without quarantine."
  default     = null
}

variable "kubernetes_api_public_cidrs" {
  type        = set(string)
  description = "Optional IPv4 CIDRs for running Terraform against the public Kubernetes API endpoint."
  default     = []
}
