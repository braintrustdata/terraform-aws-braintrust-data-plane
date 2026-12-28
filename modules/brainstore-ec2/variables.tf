variable "deployment_name" {
  type        = string
  description = "The name of the deployment"
}

variable "legacy_filesystem_tuning" {
  type        = bool
  description = "Preserve legacy ext4 formatting, mount options, and kernel settings. Set to false to enable XFS and tuned writeback and reclaim settings for Brainstore EC2 nodes."
  default     = true
}

variable "instance_type" {
  type        = string
  description = "The instance type to use for the Brainstore reader nodes.  Recommended Graviton instance type with 16GB of memory and a local SSD for cache data."
  default     = "m8gd.4xlarge"
}

variable "license_key_secret_arn" {
  type        = string
  description = "ARN of the Secrets Manager secret containing the Brainstore license key."
  validation {
    condition     = var.license_key_secret_arn != null && length(var.license_key_secret_arn) > 0
    error_message = "The license key secret ARN cannot be empty."
  }
}

variable "license_key_secret_version" {
  type        = string
  description = "Version ID of the license key secret. Baked into user_data so rotating the key forces a rolling instance refresh."
}

variable "instance_count" {
  type        = number
  description = "The number of reader instances to create"
  default     = 2
}

variable "port" {
  type        = number
  description = "The port to use for the Brainstore"
  default     = 4000
}

variable "version_override" {
  type        = string
  description = "Lock Brainstore on a specific version. Don't set this unless instructed by Braintrust."
  default     = null
}

variable "instance_key_pair_name" {
  type        = string
  description = "Optional. The name of the key pair to use for the Brainstore instances"
  default     = null
}

variable "kms_key_arn" {
  type        = string
  description = "The ARN of the KMS key to use for encrypting the Brainstore disks and S3 bucket. If not provided, AWS managed keys will be used."
}

variable "vpc_id" {
  type        = string
  description = "The ID of the VPC where Brainstore resources will be created"
}

variable "authorized_security_groups" {
  type        = map(string)
  description = "Map of security group names to their IDs that are authorized to access the Brainstore ELB. Format: { name = <security_group_id> }"
  default     = {}
}

variable "loop_runtime_security_groups" {
  type        = map(string)
  description = "Loop runtime security groups authorized to reach the Brainstore ELB. Kept separate so baseline ingress does not wait for Loop startup."
  default     = {}
}

variable "authorized_security_groups_ssh" {
  type        = map(string)
  description = "Map of security group names to their IDs that are authorized to access Brainstore instances via SSH. Format: { name = <security_group_id> }"
  default     = {}
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "The IDs of the private subnets where Brainstore instances will be launched"
}

# Brainstore depends on the existing Postgres database and Redis instance.
variable "database_secret_arn" {
  type        = string
  description = "The ARN of the secret containing database credentials"
}

variable "database_host" {
  type        = string
  description = "The hostname of the database"
}

variable "database_port" {
  type        = string
  description = "The port of the database"
}

variable "redis_url_secret_arn" {
  type        = string
  description = "ARN of the Secrets Manager secret containing the fully-rendered Redis URL. Fetched at boot to set BRAINSTORE_REDIS_URI and BRAINSTORE_XACT_MANAGER_URI."
}

variable "redis_url_secret_version_id" {
  type        = string
  description = "Secrets Manager version id for the Redis URL secret. Passed into user data so secret content changes force a launch-template update and instance refresh."
}

variable "extra_env_vars" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore reader or dual use nodes"
  default     = {}
}

variable "extra_secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  description = "Extra secrets fetched at boot into /etc/brainstore.env on every Brainstore EC2 role. valueFrom is a Secrets Manager ARN, optionally with :json-key:stage:version-id. Specify a version stage or a version ID, never both. Omit both to use AWSCURRENT. The secret must use the deployment KMS key or the default Secrets Manager key."
  default     = []

  validation {
    condition = alltrue([
      for s in var.extra_secrets : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+(:[^:]*:([^:]*:|:[^:]*))?$", s.valueFrom))
    ])
    error_message = "extra_secrets valueFrom must be a Secrets Manager secret ARN, optionally with :json-key:stage:version-id. Set at most one of stage and version-id."
  }

  validation {
    condition = length(setintersection(toset([for s in var.extra_secrets : s.name]), toset([
      "BRAINSTORE_LICENSE_KEY",
      "BRAINSTORE_METADATA_URI",
      "BRAINSTORE_WAL_URI",
      "BRAINSTORE_REDIS_URI",
      "BRAINSTORE_XACT_MANAGER_URI",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
      "BRAINTRUST_CUSTOM_CA_BUNDLE",
    ]))) == 0
    error_message = "Do not reuse a module-owned secret name in extra_secrets."
  }
}

variable "extra_env_vars_writer" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore writer nodes if enabled"
  default     = {}
}

variable "writer_instance_count" {
  type        = number
  description = "Dedicated writer count, or the minimum when backlog autoscaling is enabled."
  default     = 1
}

variable "writer_backlog_autoscaling" {
  description = "Opt in to dedicated writer scaling on uncompacted segments per permit. Set max_capacity above the writer count. Null keeps a fixed count."
  type = object({
    max_capacity        = number
    scale_out_threshold = optional(number, 0.6)
  })
  default = null

  validation {
    condition = var.writer_backlog_autoscaling == null ? true : (
      var.writer_instance_count >= 1 && floor(var.writer_instance_count) == var.writer_instance_count &&
      var.writer_backlog_autoscaling.max_capacity > var.writer_instance_count &&
      floor(var.writer_backlog_autoscaling.max_capacity) == var.writer_backlog_autoscaling.max_capacity &&
      var.writer_backlog_autoscaling.scale_out_threshold > 0 && var.writer_backlog_autoscaling.scale_out_threshold <= 1000000
    )
    error_message = "Backlog scaling requires dedicated EC2 writers, an integer maximum above the positive integer minimum, and a threshold in (0, 1000000]."
  }
}

variable "writer_instance_type" {
  type        = string
  description = "The instance type to use for the Brainstore writer nodes"
  default     = "m8gd.8xlarge"
}

variable "monitoring_telemetry" {
  description = <<-EOT
    The telemetry to send to Braintrust's control plane to monitor your deployment. Should be in the form of comma-separated values.

    Available options:
    - status: Health check information (default)
    - metrics: System metrics (CPU/memory) and Braintrust-specific metrics like indexing lag (default)
    - usage: Billing usage telemetry for aggregate usage metrics
    - memprof: Memory profiling statistics and heap usage patterns
    - logs: Application logs
    - traces: Distributed tracing data
  EOT
  type        = string
  default     = "status,metrics,usage"

  validation {
    condition = var.monitoring_telemetry == "" || alltrue([
      for item in split(",", var.monitoring_telemetry) :
      contains(["metrics", "logs", "traces", "status", "memprof", "usage"], trimspace(item))
    ])
    error_message = "The monitoring_telemetry value must be a comma-separated list containing only: metrics, logs, traces, status, memprof, usage."
  }
}

variable "internal_observability_api_key_secret_arn" {
  type        = string
  description = "Secret ARN for the Datadog API key. internal_observability_enabled controls the Datadog agent."
  default     = ""
}

variable "internal_observability_api_key_secret_version" {
  type        = string
  description = "Version ID of the observability API key secret. Baked into user_data so rotating the key forces a rolling instance refresh."
  default     = ""
}

variable "internal_observability_env_name" {
  type        = string
  description = "Support for internal observability agent. Do not set this unless instructed by support."
  default     = ""
}

variable "internal_observability_region" {
  type        = string
  description = "Support for internal observability agent. Do not set this unless instructed by support."
  default     = "us5"
}

variable "function_secret_arn" {
  type        = string
  description = "Optional ARN of the Secrets Manager secret containing FUNCTION_SECRET_KEY. Defaults to service_token_secret_arn."
  default     = null
}

variable "service_token_secret_arn" {
  type        = string
  description = "The ARN of the Secrets Manager secret containing SERVICE_TOKEN_SECRET_KEY."
}

variable "custom_ca_bundle_secret_arn" {
  type        = string
  description = "Optional ARN of the secret containing a PEM-encoded custom CA bundle."
  default     = null
}

variable "braintrust_api_url" {
  type        = string
  description = "Internal API URL for Brainstore callbacks. Null leaves BRAINTRUST_API_URL unset unless supplied through extra_env_vars."
  default     = null
}

variable "ai_proxy_url_ssm_parameter" {
  type        = string
  description = "Selector for the SSM parameter holding the URL Brainstore uses for BRAINSTORE_AI_PROXY_URL. Either a bare \"<name>\" or a version-pinned \"<name>:<version>\". When a version is pinned, it is baked into user_data so a URL change forces a rolling instance refresh."
}

variable "brainstore_s3_bucket_arn" {
  type        = string
  description = "The ARN of the S3 bucket used by Brainstore"
}

variable "lambda_responses_s3_bucket_arn" {
  type        = string
  description = "The ARN of the Lambda responses S3 bucket"
}

variable "code_bundle_s3_bucket_arn" {
  type        = string
  description = "The ARN of the code bundle S3 bucket"
}

variable "instance_profile_arn" {
  type        = string
  description = "ARN of the instance profile for the Brainstore EC2 instances. Pass the brainstore_instance_profile_arn output of modules/iam so the launch templates wait for the Brainstore role's policies."
}

variable "brainstore_instance_security_group_id" {
  type        = string
  description = "The ID of the security group to use for the Brainstore instances"
}

variable "custom_tags" {
  description = "Custom tags to apply to all created resources"
  type        = map(string)
  default     = {}
}

variable "custom_post_install_script" {
  type        = string
  description = "Optional custom bash script to run at the end of the user-data script for additional setup or configuration. Supports multi-line scripts. For complex scripts, it's recommended to store the script in a separate file and load it using file() or templatefile(). Example: file(\"$${path.module}/scripts/brainstore-post-install.sh\")"
  default     = ""
}

variable "cache_file_size_reader" {
  type        = string
  description = "Optional. Override the cache file size for reader nodes (e.g., '50gb'). If not set, automatically calculates 90% of the ephemeral storage size."
  default     = null
}

variable "cache_file_size_writer" {
  type        = string
  description = "Optional. Override the cache file size for writer nodes (e.g., '100gb'). If not set, automatically calculates 50% of the ephemeral storage size."
  default     = null
}

variable "automation_writer_instance_count" {
  type        = number
  description = "Legacy automation writer minimum. Used when automation_writer_min_capacity is unset."
  default     = 0

  validation {
    condition     = var.automation_writer_instance_count >= 0 && floor(var.automation_writer_instance_count) == var.automation_writer_instance_count
    error_message = "automation_writer_instance_count must be a non-negative integer."
  }
}

variable "automation_writer_min_capacity" {
  type        = number
  description = "Minimum automation writer count (at least 1). Set with automation_writer_max_capacity, or omit both to use automation_writer_instance_count."
  default     = null

  validation {
    condition     = var.automation_writer_min_capacity == null ? true : (var.automation_writer_min_capacity >= 1 && floor(var.automation_writer_min_capacity) == var.automation_writer_min_capacity)
    error_message = "automation_writer_min_capacity must be a positive integer."
  }
}

variable "automation_writer_max_capacity" {
  type        = number
  description = "Maximum automation writer count (at least 1). Set with automation_writer_min_capacity, or omit both to use twice automation_writer_instance_count."
  default     = null

  validation {
    condition     = (var.automation_writer_min_capacity == null) == (var.automation_writer_max_capacity == null)
    error_message = "automation_writer_min_capacity and automation_writer_max_capacity must both be set or both be null."
  }

  validation {
    condition     = var.automation_writer_max_capacity == null ? true : (var.automation_writer_max_capacity >= 1 && floor(var.automation_writer_max_capacity) == var.automation_writer_max_capacity)
    error_message = "automation_writer_max_capacity must be a positive integer."
  }

  validation {
    condition     = var.automation_writer_max_capacity == null ? true : var.automation_writer_max_capacity >= coalesce(var.automation_writer_min_capacity, var.automation_writer_instance_count)
    error_message = "automation_writer_max_capacity must be greater than or equal to the effective automation writer minimum capacity."
  }
}

variable "automation_writer_target_cpu_utilization" {
  type        = number
  description = "Target average CPU utilization percentage for dedicated Brainstore automation writer autoscaling."
  default     = 50

  validation {
    condition     = var.automation_writer_target_cpu_utilization >= 1 && var.automation_writer_target_cpu_utilization <= 100
    error_message = "automation_writer_target_cpu_utilization must be between 1 and 100."
  }
}

variable "automation_writer_target_memory_utilization" {
  type        = number
  description = "Target average memory utilization percentage for dedicated Brainstore automation writer autoscaling."
  default     = 50

  validation {
    condition     = var.automation_writer_target_memory_utilization >= 1 && var.automation_writer_target_memory_utilization <= 100
    error_message = "automation_writer_target_memory_utilization must be between 1 and 100."
  }
}

variable "automation_writer_queue_autoscaling" {
  type        = bool
  description = "Scale dedicated automation writers on automation queue depth and query executor headroom instead of CPU and memory. Enable only with a Brainstore version that emits the automation autoscaling metrics."
  default     = false
}

variable "automation_writer_instance_type" {
  type        = string
  description = "The instance type to use for the Brainstore automation writer nodes"
  default     = "m8gd.8xlarge"
}

variable "extra_env_vars_automation_writer" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore automation writer nodes if enabled"
  default     = {}
}

variable "cache_file_size_automation_writer" {
  type        = string
  description = "Optional. Override the cache file size for automation writer nodes (e.g., '100gb'). If not set, automatically calculates 75% of the ephemeral storage size."
  default     = null
}

variable "fast_reader_instance_count" {
  type        = number
  description = "The number of dedicated fast reader nodes to create"
  default     = 0
}

variable "fast_reader_instance_type" {
  type        = string
  description = "The instance type to use for the Brainstore fast reader nodes"
  default     = "m8gd.4xlarge"
}

variable "extra_env_vars_fast_reader" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore fast reader nodes if enabled"
  default     = {}
}

variable "cache_file_size_fast_reader" {
  type        = string
  description = "Optional. Override the cache file size for fast reader nodes (e.g., '50gb'). If not set, automatically calculates 90% of the ephemeral storage size."
  default     = null
}

variable "skip_pg_for_brainstore_objects" {
  type        = string
  description = "If set, adds BRAINSTORE_ASYNC_SCORING_OBJECTS and BRAINSTORE_LOG_AUTOMATIONS_OBJECTS to the Brainstore EC2 node environment."
  default     = ""
  validation {
    condition     = var.skip_pg_for_brainstore_objects == "" || var.skip_pg_for_brainstore_objects == "all" || startswith(var.skip_pg_for_brainstore_objects, "include:") || startswith(var.skip_pg_for_brainstore_objects, "exclude:")
    error_message = "skip_pg_for_brainstore_objects must be an empty string (disabled), \"all\", or start with \"include:\" or \"exclude:\"."
  }
}

variable "locks_s3_path" {
  type        = string
  description = "S3 path prefix under the Brainstore bucket for BRAINSTORE_LOCKS_URI (the path part only, not the bucket)."
  default     = "/locks"
}

variable "internal_observability_enabled" {
  type        = bool
  description = "Enable internal observability with a value known at plan time."
  default     = false
}

variable "ecs_backlog_namespace" {
  type        = string
  description = "Deployment-specific CloudWatch namespace for ECS reader backlog. Null disables reporting."
  default     = null
}
