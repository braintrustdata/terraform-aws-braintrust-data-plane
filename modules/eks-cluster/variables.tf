variable "deployment_name" {
  type        = string
  description = "Name of the Braintrust data plane."
}

variable "vpc_id" {
  type        = string
  description = "Data plane VPC."
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "Private data plane subnets in three distinct availability zones."
}

variable "kms_key_arn" {
  type        = string
  description = "KMS key for Kubernetes secrets and node root disks."
}

variable "permissions_boundary_arn" {
  type        = string
  description = "Permissions boundary for EKS cluster and node roles."
  default     = null
}

variable "custom_tags" {
  type        = map(string)
  description = "Tags for the deployment."
}

variable "kubernetes_version" {
  type        = string
  description = "EKS Kubernetes minor version."
}

variable "admin_role_arn" {
  type        = string
  description = "ARN of the customer-owned IAM role that administers Kubernetes and deploys Helm."
}

variable "public_endpoint_cidrs" {
  type        = set(string)
  description = "CIDRs allowed to access the EKS API publicly. An empty set keeps the endpoint private."
  default     = []

  validation {
    condition = alltrue([
      for cidr in var.public_endpoint_cidrs : can(cidrnetmask(cidr)) && try(tonumber(split("/", cidr)[1]) > 0, false)
    ])
    error_message = "EKS public endpoint CIDRs must be IPv4 networks with a prefix greater than zero."
  }
}

variable "node_groups" {
  type = map(object({
    instance_type         = string
    node_count            = number
    root_disk_size_gib    = number
    ephemeral_storage_gib = optional(number)
  }))
  description = "EKS managed node groups for services and Brainstore."
}

variable "authorized_security_groups" {
  type        = map(string)
  description = "Named security groups allowed to reach the private Kubernetes API."
}
