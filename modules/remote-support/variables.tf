variable "deployment_name" {
  description = "Name of the deployment. Used for resource naming"
  type        = string
}

variable "enable_braintrust_support_logs_access" {
  description = "Enable Cloudwatch logs access for Braintrust staff"
  type        = bool
  default     = false
}

variable "enable_braintrust_support_shell_access" {
  description = "Enable Bastion shell access for Braintrust staff. This will create a bastion host and a security group that allows EC2 instance connect access from the Braintrust IAM Role."
  type        = bool
  default     = false
}

variable "vpc_id" {
  description = "ID of the VPC where the bastion host will be deployed"
  type        = string
}

variable "public_subnet_ids" {
  description = "List of public subnet IDs where the EC2 instance connect endpoint can be deployed"
  type        = list(string)
  validation {
    condition     = length(var.public_subnet_ids) >= 1
    error_message = "There must be at least one public subnet in the VPC."
  }
}

variable "private_subnet_ids" {
  description = "List of private subnet IDs where the bastion host can be deployed"
  type        = list(string)
  validation {
    condition     = length(var.private_subnet_ids) >= 1
    error_message = "There must be at least one private subnet in the VPC."
  }
}

variable "database_host" {
  description = "Hostname of the database"
  type        = string
}

variable "database_port" {
  description = "Port of the database"
  type        = number
  default     = 5432
}

variable "database_secret_arn" {
  description = "ARN of the database credentials secret"
  type        = string
}

variable "database_credentials_kms_key_arn" {
  description = "Optional ARN of the customer-managed KMS key encrypting a caller-provided database credentials secret."
  type        = string
  default     = null
}

variable "redis_url_secret_arn" {
  description = "ARN of the Secrets Manager secret containing the fully-rendered Redis URL"
  type        = string
}

variable "redis_url_secret_version_id" {
  description = "Secrets Manager version id for the Redis URL secret. Passed into bastion user data so secret content changes replace the instance."
  type        = string
}

variable "kms_key_arn" {
  description = "ARN of the KMS key to use for encrypting the bastion host"
  type        = string
}

variable "lambda_function_arns" {
  description = "List of Lambda function ARNs to make available to the bastion host"
  type        = list(string)
  default     = []
}

variable "permissions_boundary_arn" {
  type        = string
  description = "ARN of the IAM permissions boundary to apply to all IAM roles created by this module"
  default     = null
}

variable "custom_tags" {
  description = "Custom tags to apply to all created resources"
  type        = map(string)
  default     = {}
}
