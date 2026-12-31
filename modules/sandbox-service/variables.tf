variable "deployment_name" {
  type        = string
  description = "Deployment name used for resource names and tags."
}

variable "vpc_id" {
  type        = string
  description = "Main data-plane VPC, managed by the root module or supplied by the caller."
}

variable "manage_existing_subnet_network_acl" {
  type        = bool
  description = "Create and associate an ACL only for caller-supplied subnets delegated to this module."
  default     = false
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "Three distinct dedicated private subnets in the data-plane VPC."

  validation {
    condition     = length(var.private_subnet_ids) == 3 && length(distinct(var.private_subnet_ids)) == 3 && alltrue([for id in var.private_subnet_ids : trimspace(id) != ""])
    error_message = "Supply three distinct, nonempty private subnet IDs."
  }
  validation {
    condition     = length(setintersection(toset(compact(var.private_subnet_ids)), toset(var.data_plane_subnet_ids))) == 0
    error_message = "Sandbox Service subnets must be separate from the main application subnets."
  }
}

variable "authorized_security_groups" {
  type        = map(string)
  description = "Named caller security groups allowed to access sandbox workers over mTLS on port 9400."
  default     = {}
}

variable "instance_types" {
  type        = list(string)
  description = "Worker instance types with local NVMe storage and nested virtualization support (c8id, m8id or r8id), in EKS launch priority order."
  default     = ["c8id.2xlarge", "c8id.4xlarge", "c8id.8xlarge", "c8id.12xlarge", "c8id.16xlarge"]

  validation {
    condition     = length(var.instance_types) > 0 && length(distinct(var.instance_types)) == length(var.instance_types) && alltrue([for value in var.instance_types : can(regex("^[cmr]8id\\.(2|4|8|12|16|24|32|48|96)xlarge$", value))])
    error_message = "Use distinct c8id, m8id or r8id worker sizes, which have local NVMe storage and support nested virtualization."
  }
}

variable "checkpoint_bucket_id" {
  type        = string
  description = "Name of the module-created or caller-provided filesystem checkpoint bucket."
}

variable "checkpoint_bucket_arn" {
  type        = string
  description = "ARN of the filesystem checkpoint bucket."
}

variable "checkpoint_bucket_kms_key_arn" {
  type        = string
  default     = null
  description = "Optional KMS key encrypting the checkpoint bucket."
}

variable "operator_role_arn" {
  type        = string
  default     = null
  description = "Optional trusted IAM role with cluster administration access."

  validation {
    condition     = var.operator_role_arn == null || can(regex("^arn:[^:]+:iam::[0-9]{12}:role/.+$", var.operator_role_arn))
    error_message = "operator_role_arn must be an IAM role ARN."
  }
}

variable "permissions_boundary_arn" {
  type        = string
  description = "Optional permissions boundary for created IAM roles."
  default     = null
}

variable "brainstore_license_key_secret_arn" {
  type        = string
  description = "Secrets Manager ARN containing the deployment license. Read by the installer at runtime."
}

variable "brainstore_license_key_secret_version" {
  type        = string
  description = "License secret version to install; changing it updates worker telemetry credentials."
}

variable "brainstore_license_key_kms_key_arn" {
  type        = string
  default     = null
  description = "Optional customer-managed KMS key for the license secret."
}

variable "monitoring_telemetry" {
  type        = string
  default     = "status,metrics,usage,traces,logs"
  description = "Value for BRAINSTORE_CONTROL_PLANE_TELEMETRY."
}

variable "internal_observability_enabled" {
  type        = bool
  default     = false
  description = "Whether internal observability delivery is enabled."
}

variable "internal_observability_env_name" {
  type        = string
  default     = ""
  description = "Environment label for internal observability."
}

variable "log_retention_days" {
  type        = number
  description = "CloudWatch retention for bootstrap function logs."
  default     = 30
}

variable "custom_tags" {
  type        = map(string)
  description = "Additional AWS resource tags."
  default     = {}
}

variable "data_plane_subnet_ids" {
  type        = list(string)
  description = "Main application subnets, which must remain separate from the three worker subnets."
}

variable "version_override" {
  type        = string
  default     = null
  description = "Release tag or build SHA for the Sandbox Service worker and guest images. The guest image must be published on ECR Public; Terraform resolves its digest through the ECR Public API. The chart stays on the release pinned in VERSIONS.json. Null or empty uses VERSIONS.json."
}
