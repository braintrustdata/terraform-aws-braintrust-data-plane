variable "deployment_name" {
  type        = string
  default     = "braintrust"
  description = "Name of this Braintrust deployment. Will be included in tags and prefixes in resources names"
}

variable "postgres_instance_type" {
  description = "Instance type for the RDS instance."
  type        = string
  default     = "db.r8g.2xlarge"
}

variable "postgres_storage_size" {
  description = "Storage size (in GB) for the RDS instance."
  type        = number
  default     = 1000
}

variable "postgres_max_storage_size" {
  description = "Maximum storage size (in GB) to allow the RDS instance to auto-scale to."
  type        = number
  default     = 4000
}

variable "postgres_storage_type" {
  description = "Storage type for the RDS instance."
  type        = string
  default     = "gp3"
}

variable "postgres_storage_iops" {
  description = "Storage IOPS for the RDS instance. Only applicable if storage_type is io1, io2, or gp3. For gp3 storage with PostgreSQL, IOPS can only be specified when storage size is >= 400GB."
  type        = number
}

variable "postgres_storage_throughput" {
  description = "Storage throughput for the RDS instance. Only applicable if storage_type is gp3. For gp3 storage with PostgreSQL, throughput can only be specified when storage size is >= 400GB."
  type        = number
}

variable "postgres_version" {
  description = "PostgreSQL engine version for the RDS instance."
  type        = string
  default     = "15"
}

variable "postgres_parameters" {
  description = "Additional or overriding parameters for the RDS parameter group, keyed by parameter name. Static parameters need apply_method = \"pending-reboot\" and take effect after a reboot."
  type = map(object({
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default = {}
}

variable "database_subnet_ids" {
  description = "Subnet IDs for the RDS instance."
  type        = list(string)
}

variable "existing_database_subnet_group_name" {
  description = "Optionally re-use an existing database subnet group. If not provided, a new subnet group will be created using the provided database_subnet_ids."
  type        = string
  default     = null
}

variable "vpc_id" {
  type        = string
  description = "ID of VPC where RDS will be deployed."
}

variable "authorized_security_groups" {
  type        = map(string)
  description = "Map of security group names to their IDs that are authorized to access the RDS instance. Format: { name = <security_group_id> }"
  default     = {}
}

variable "loop_runtime_security_groups" {
  type        = map(string)
  description = "Loop runtime security groups authorized to reach RDS. Kept separate so baseline ingress does not wait for Loop startup."
  default     = {}
}

variable "custom_security_group_ids" {
  type        = list(string)
  description = "Advanced: Use existing security group IDs instead of the one created by this module. When non-empty, this module will not create or manage the RDS security group or its ingress/egress rules."
  default     = []
}

variable "kms_key_arn" {
  description = "KMS key ARN to use for encrypting resources. If not provided, the default AWS managed key is used. DO NOT change this after deployment. If you do, it will attempt to destroy your DB."
  type        = string
  default     = null
}

variable "multi_az" {
  description = "Specifies if the RDS instance is multi-AZ. Increases cost but provides higher availability. Recommended for production environments."
  type        = bool
  default     = false
}

variable "auto_minor_version_upgrade" {
  description = "Indicates that minor engine upgrades will be applied automatically to the DB instance during the maintenance window. When true you will have to set your postgres_version to only the major number or you will see drift. e.g. '15' instead of '15.7'"
  type        = bool
  default     = true
}

variable "backup_retention_period" {
  description = "Number of days to retain automated RDS backups."
  type        = number
  default     = 14
}

variable "backup_window" {
  description = "The daily time range (in UTC) during which automated RDS backups are created. Format: hh24:mi-hh24:mi."
  type        = string
  default     = "00:00-00:30"
}

variable "apply_immediately" {
  description = "When true, RDS applies eligible changes immediately instead of during the next maintenance window. This includes queued modifications and can cause downtime."
  type        = bool
  default     = false
}

variable "maintenance_window" {
  description = "The weekly time range (in UTC) during which system maintenance can occur. Format: ddd:hh24:mi-ddd:hh24:mi. Default is Mon 08:00-11:00 UTC (12am-3am PST)."
  type        = string
  default     = "Mon:08:00-Mon:11:00"
}

variable "DANGER_disable_deletion_protection" {
  description = "Disable deletion protection for the database. Do not disable this unless you fully intend to destroy the database."
  type        = bool
  default     = false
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

variable "replicate_source_db" {
  description = "ARN of an existing RDS instance to create the main database as a read replica of. The replica inherits username, password and db_name from the source. Remove after promoting."
  type        = string
  default     = null
}

variable "replicate_source_credentials_secret_arn" {
  description = "ARN of a secret with JSON \"username\" and \"password\" fields holding the source database's master credentials. Seeds the database secret instead of a random password. Its value is only used when the secret is first created, but it is read on every plan while set."
  type        = string
  default     = null
}
