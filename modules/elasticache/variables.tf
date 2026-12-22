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
  description = "Existing ElastiCache subnet group name in this VPC. When null, create a subnet group using subnet_ids. Changing the name on an existing Redis deployment replaces Redis. Must be null when create_redis is false."

  validation {
    condition     = var.existing_elasticache_subnet_group_name == null ? true : trimspace(var.existing_elasticache_subnet_group_name) != ""
    error_message = "existing_elasticache_subnet_group_name must be null or a non-empty subnet group name."
  }

  validation {
    condition     = var.create_redis || var.existing_elasticache_subnet_group_name == null
    error_message = "existing_elasticache_subnet_group_name must be null when create_redis is false."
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
  description = "Advanced: Use existing security group IDs instead of the one created by this module. When non-empty, this module will not create or manage the ElastiCache security group or its ingress/egress rules. Must be empty when create_redis is false; this module does not modify an existing Redis security group."
  default     = []

  validation {
    condition     = var.create_redis || length(var.custom_security_group_ids) == 0
    error_message = "custom_security_group_ids must be empty when create_redis is false. This module does not modify an existing Redis security group."
  }
}

variable "create_redis" {
  type        = bool
  description = "Whether this module creates ElastiCache Redis (the default). Set to false to use an existing Redis endpoint via existing_redis_host and existing_redis_port. The module then creates no ElastiCache cluster, replication group, subnet group, security group, or ingress rules, and still stores redis://host:port in the Redis URL secret. Set this to false only on a new stack's first apply. Setting it to false on a stack that already applied the module Redis destroys that cluster. This module does not import an existing cluster and does not modify the existing Redis security group. Allow TCP on the existing Redis port from the API security group (API tasks and service Lambdas), the Brainstore instance security group, and the gateway task security group. When Loop is enabled, also allow the Loop Runtime task security group. When support shell access is enabled, also allow the remote support bastion security group."
  default     = true
}

variable "existing_redis_host" {
  type        = string
  description = "Hostname of an existing Redis endpoint when create_redis is false. No scheme and no port. The caller owns the endpoint; this module only stores redis://host:port in the Redis URL secret. Must be null when create_redis is true."
  default     = null

  validation {
    condition     = var.create_redis ? var.existing_redis_host == null : var.existing_redis_host != null
    error_message = "existing_redis_host is required when create_redis is false, and must be null when create_redis is true."
  }

  validation {
    condition = var.existing_redis_host == null ? true : (
      trimspace(var.existing_redis_host) == var.existing_redis_host &&
      length(var.existing_redis_host) <= 253 &&
      can(regex("^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$", var.existing_redis_host))
    )
    error_message = "existing_redis_host must be a hostname with no scheme and no port."
  }
}

variable "existing_redis_port" {
  type        = number
  description = "Port of an existing Redis endpoint when create_redis is false. An integer from 1 to 65535. Must be null when create_redis is true."
  default     = null

  validation {
    condition     = var.create_redis ? var.existing_redis_port == null : var.existing_redis_port != null
    error_message = "existing_redis_port is required when create_redis is false, and must be null when create_redis is true."
  }

  validation {
    condition = var.existing_redis_port == null ? true : (
      var.existing_redis_port >= 1 &&
      var.existing_redis_port <= 65535 &&
      var.existing_redis_port == floor(var.existing_redis_port)
    )
    error_message = "existing_redis_port must be an integer from 1 to 65535."
  }
}

variable "use_redis_replication_group" {
  description = "Use an ElastiCache replication group instead of the legacy single-node ElastiCache cluster. Existing deployments should leave this false until following the documented Redis migration procedure. Must be false when create_redis is false. An existing Redis endpoint is a plaintext redis://host:port URL."
  type        = bool

  validation {
    condition     = var.create_redis || !var.use_redis_replication_group
    error_message = "use_redis_replication_group must be false when create_redis is false. An existing Redis endpoint is a plaintext redis://host:port URL."
  }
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
  description = "Engine version. Valkey requires an explicit Valkey version such as 8.2; the 7.0 default is a Redis OSS version."
  default     = "7.0"

  validation {
    condition = (
      var.redis_engine == "redis" ||
      can(regex("^(7\\.2|([89]|[1-9][0-9]+)\\.[0-9]+)$", var.redis_version))
    )
    error_message = "redis_engine = \"valkey\" requires redis_version set to a Valkey version, 7.2 or later in major.minor form (for example 8.2). The default 7.0 is a Redis OSS version."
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
