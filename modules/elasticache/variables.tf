variable "deployment_name" {
  type        = string
  description = "Name of this deployment. Will be included in resource names"
}

variable "subnet_ids" {
  type        = list(string)
  description = "List of subnet IDs for the ElastiCache subnet group"
}

variable "existing_elasticache_subnet_group_name" {
  type        = string
  default     = null
  description = "Existing ElastiCache subnet group name in this VPC. When null, create a subnet group using subnet_ids. Changing the name on an existing Redis deployment replaces Redis."

  validation {
    condition     = var.existing_elasticache_subnet_group_name == null ? true : trimspace(var.existing_elasticache_subnet_group_name) != ""
    error_message = "existing_elasticache_subnet_group_name must be null or a non-empty subnet group name."
  }
}

variable "vpc_id" {
  type        = string
  description = "ID of VPC where Elasticache will be deployed."
}

variable "kms_key_arn" {
  type        = string
  description = "KMS key ARN used to encrypt Redis URL secret."
}

variable "authorized_security_groups" {
  type        = map(string)
  description = "Map of security group names to their IDs that are authorized to access Elasticache. Format: { name = <security_group_id> }"
  default     = {}
}

variable "loop_runtime_security_groups" {
  type        = map(string)
  description = "Loop runtime security groups authorized to reach Redis. Kept separate so baseline ingress does not wait for Loop startup."
  default     = {}
}

variable "custom_security_group_ids" {
  type        = list(string)
  description = "Advanced: Use existing security group IDs instead of the one created by this module. When non-empty, this module will not create or manage the ElastiCache security group or its ingress/egress rules."
  default     = []
}

variable "use_redis_replication_group" {
  description = "Use an ElastiCache replication group instead of the legacy single-node ElastiCache cluster. Existing deployments should leave this false until following the documented Redis migration procedure."
  type        = bool
}

variable "redis_instance_type" {
  type        = string
  description = "Instance type for the Redis cluster"
  default     = "cache.r7g.large"
}

variable "redis_engine" {
  type        = string
  description = "ElastiCache engine for the replication group. Valid values: redis, valkey. Valkey requires use_redis_replication_group = true."
  default     = "redis"

  validation {
    condition     = contains(["redis", "valkey"], var.redis_engine)
    error_message = "redis_engine must be \"redis\" or \"valkey\"."
  }

  validation {
    condition     = var.redis_engine == "redis" || var.use_redis_replication_group
    error_message = "redis_engine = \"valkey\" requires use_redis_replication_group = true. The legacy single-node ElastiCache cluster only supports Redis."
  }
}

variable "redis_version" {
  type        = string
  description = "Engine version. When null, defaults to 7.0 for Redis and 8.2 for Valkey."
  default     = null

  validation {
    condition = (
      var.redis_version == null ||
      var.redis_engine == "redis" ||
      can(regex("^(7\\.2|([89]|[1-9][0-9]+)\\.[0-9]+)$", var.redis_version))
    )
    error_message = "Valkey requires engine version 7.2 or later, in major.minor form (for example 8.2). Redis OSS versions such as 7.0 are not valid Valkey versions."
  }
}

variable "apply_immediately" {
  type        = bool
  description = "Apply Redis changes immediately instead of during the maintenance window"
  default     = false
}
variable "custom_tags" {
  description = "Custom tags to apply to all created resources"
  type        = map(string)
  default     = {}
}
