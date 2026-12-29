variable "deployment_name" {
  type        = string
  description = "Name of this deployment. Will be included in resource names."
}

variable "custom_tags" {
  type        = map(string)
  description = "Tags to apply to created resources."
  default     = {}
}

variable "fleet_name" {
  type        = string
  description = "Short name of this Brainstore fleet, used in resource names (e.g. burst)."

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{0,9}$", var.fleet_name))
    error_message = "fleet_name must be 1 to 10 lowercase letters or digits, starting with a letter, so ALB and target group names fit in 32 characters."
  }
}

variable "role" {
  type        = string
  description = "Brainstore role of the fleet: reader or fast_reader. fast_reader adds the fast reader environment of the Brainstore EC2 fast readers."

  validation {
    condition     = contains(["reader", "fast_reader"], var.role)
    error_message = "role must be reader or fast_reader."
  }
}

variable "service_name" {
  type        = string
  description = "ECS service name. Defaults to brainstore-<fleet_name>-<role>. Don't use brainstore-reader-<name>: Brainstore reads that as a dedicated pool."
  default     = null
}

variable "role_tag" {
  type        = string
  description = "BrainstoreRole tag of the ALB and ECS service. Defaults to the fleet and role in title case, e.g. BurstReader."
  default     = null
}

variable "host_role_tag" {
  type        = string
  description = "BrainstoreRole tag of the hosts, which Brainstore reports as its role. Defaults to role_tag."
  default     = null
}

variable "kms_key_arn" {
  type        = string
  description = "KMS key ARN for EBS volumes, logs, and the Secrets Manager secrets the tasks read."
}

variable "permissions_boundary_arn" {
  type        = string
  description = "ARN of the IAM permissions boundary to apply to the fleet IAM roles."
  default     = null
}

variable "brainstore_iam_role_name" {
  type        = string
  description = "Name of the Brainstore IAM role, shared with the Brainstore EC2 instances. Used for the hosts' instance profile and as the task role. It must trust ecs-tasks.amazonaws.com and have AmazonEC2ContainerServiceforEC2Role."
}

variable "brainstore_iam_role_arn" {
  type        = string
  description = "ARN of the Brainstore IAM role (see brainstore_iam_role_name)."
}

variable "ecs_cluster_name" {
  type        = string
  description = "Name of the ECS cluster the fleet's hosts join."
}

variable "ecs_cluster_arn" {
  type        = string
  description = "ARN of the ECS cluster for the fleet's services. Pass it only once the fleet's capacity provider is associated with the cluster."
}

variable "vpc_id" {
  type        = string
  description = "VPC ID for the fleet ALB and hosts."
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "Private subnet IDs for the fleet ALB and host ASG."

  validation {
    condition     = length(var.private_subnet_ids) >= 2 && length(distinct(var.private_subnet_ids)) == length(var.private_subnet_ids)
    error_message = "private_subnet_ids must contain at least 2 unique subnet IDs."
  }
}

variable "authorized_security_groups" {
  type        = map(string)
  description = "Security groups authorized to reach the fleet ALB on port 4000 (e.g. API)."
  default     = {}
}

variable "brainstore_instance_security_group_id" {
  type        = string
  description = "Shared Brainstore instance security group. Hosts join it so the database, Redis, and API accept them like Brainstore EC2 instances."
}

variable "instance_type" {
  type        = string
  description = "Host instance type. Must be Graviton (arm64) with local NVMe storage. One task runs per host."
}

variable "min_count" {
  type        = number
  description = "Minimum number of tasks (and hosts)."

  validation {
    condition     = var.min_count >= 1
    error_message = "min_count must be at least 1."
  }
}

variable "max_count" {
  type        = number
  description = "Maximum number of tasks. The ASG allows twice as many hosts, for rolling deployments."
}

variable "cpu_target_utilization" {
  type        = number
  description = "Average CPU utilization that service autoscaling targets."
  default     = 70

  validation {
    condition     = var.cpu_target_utilization > 0 && var.cpu_target_utilization <= 100
    error_message = "cpu_target_utilization must be between 1 and 100."
  }
}

variable "alb_idle_timeout" {
  type        = number
  description = "Idle timeout in seconds for the fleet ALB."
  default     = 900

  validation {
    condition     = var.alb_idle_timeout >= 1 && var.alb_idle_timeout <= 4000
    error_message = "alb_idle_timeout must be between 1 and 4000 seconds."
  }
}

variable "alb_client_keep_alive" {
  type        = number
  description = "Client keep-alive duration in seconds for the fleet ALB."
  default     = 3600

  validation {
    condition     = var.alb_client_keep_alive >= 60 && var.alb_client_keep_alive <= 604800
    error_message = "alb_client_keep_alive must be between 60 and 604800 seconds."
  }
}

variable "deregistration_delay" {
  type        = number
  description = "Seconds the ALB keeps draining a deregistered task. Keep it above the Brainstore query timeout (32s by default)."
  default     = 35

  validation {
    condition     = var.deregistration_delay >= 0 && var.deregistration_delay <= 3600
    error_message = "deregistration_delay must be between 0 and 3600 seconds."
  }
}

variable "log_retention_days" {
  type        = number
  description = "CloudWatch log retention days for the fleet container logs."
  default     = 14
}

variable "brainstore_version" {
  type        = string
  description = "Brainstore image tag."
}

variable "braintrust_api_url" {
  type        = string
  description = "Internal API URL. The readers use it for BRAINTRUST_API_URL and BRAINSTORE_AI_PROXY_URL, like Brainstore EC2 instances in ECS mode."
}

variable "monitoring_telemetry" {
  type        = string
  description = "Value for BRAINSTORE_CONTROL_PLANE_TELEMETRY."
}

variable "skip_pg_for_brainstore_objects" {
  type        = string
  description = "Same as the root variable. Sets the Brainstore object-type env vars when not empty."
  default     = ""
}

variable "extra_env_vars" {
  type        = map(string)
  description = "Extra non-secret environment variables for the Brainstore containers. Use extra_secrets for secrets."
  default     = {}

  validation {
    condition = length(setintersection(keys(var.extra_env_vars), toset([
      "BRAINSTORE_LICENSE_KEY",
      "LAUNCHDARKLY_SDK_KEY",
      "DD_API_KEY",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
      "BRAINSTORE_METADATA_URI",
      "BRAINSTORE_WAL_URI",
      "BRAINSTORE_REDIS_URI",
      "BRAINSTORE_XACT_MANAGER_URI",
      "BRAINTRUST_CUSTOM_CA_BUNDLE",
    ]))) == 0
    error_message = "Do not set secret-shaped keys in extra_env_vars. Use extra_secrets."
  }
}

variable "extra_secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  description = "Extra ECS secrets for the Brainstore containers. valueFrom is a Secrets Manager ARN, optionally pinned as ARN:::version-id. The secret must use the deployment KMS key or the default Secrets Manager key."
  default     = []

  validation {
    condition = alltrue([
      for s in var.extra_secrets : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom))
    ])
    error_message = "extra_secrets valueFrom must be a Secrets Manager secret ARN, optionally with :json-key:stage:version-id."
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

variable "brainstore_s3_bucket_arn" {
  type        = string
  description = "ARN of the Brainstore S3 bucket."
}

variable "lambda_responses_s3_bucket_arn" {
  type        = string
  description = "ARN of the Lambda responses S3 bucket (Brainstore response cache)."
}

variable "code_bundle_s3_bucket_arn" {
  type        = string
  description = "ARN of the code bundle S3 bucket."
}

variable "locks_s3_path" {
  type        = string
  description = "S3 path prefix for Brainstore locks in the Brainstore bucket."
}

variable "database_url_secret_arn" {
  type        = string
  description = "Secrets Manager ARN of the full Postgres URL, for BRAINSTORE_METADATA_URI and BRAINSTORE_WAL_URI."
}

variable "database_url_secret_version_id" {
  type        = string
  description = "Version ID of the Postgres URL secret. Pinned in the task definition."
}

variable "redis_url_secret_arn" {
  type        = string
  description = "Secrets Manager ARN of the Redis URL."
}

variable "redis_url_secret_version_id" {
  type        = string
  description = "Version ID of the Redis URL secret. Pinned in the task definition."
}

variable "function_secret_arn" {
  type        = string
  description = "Secrets Manager ARN for FUNCTION_SECRET_KEY: the function keyring, else the function tools secret."
}

variable "service_token_secret_arn" {
  type        = string
  description = "Secrets Manager ARN for SERVICE_TOKEN_SECRET_KEY: the service token keyring, else the function tools secret."
}

variable "license_key_secret_arn" {
  type        = string
  description = "Secrets Manager ARN of the Brainstore license key."
}

variable "license_key_secret_version" {
  type        = string
  description = "Version ID of the Brainstore license key secret. Pinned in the task definition."
}

variable "license_key_kms_key_arn" {
  type        = string
  description = "KMS key ARN for a caller-provided Brainstore license key secret, or null."
  default     = null
}

variable "custom_ca_bundle_secret_arn" {
  type        = string
  description = "Optional Secrets Manager ARN of a PEM CA bundle, injected as BRAINTRUST_CUSTOM_CA_BUNDLE."
  default     = null
}

variable "custom_ca_bundle_kms_key_arn" {
  type        = string
  description = "Optional KMS key ARN for the custom CA bundle secret."
  default     = null
}

variable "internal_observability_enabled" {
  type        = bool
  description = "Run the internal Datadog agent on every host. Known at plan time."
  default     = false
}

variable "internal_observability_api_key_secret_arn" {
  type        = string
  description = "Secret ARN for the Datadog API key."
  default     = ""
}

variable "internal_observability_api_key_secret_version" {
  type        = string
  description = "Version ID of the Datadog API key secret. Pinned in the agent task definition."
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

variable "network_mode" {
  type        = string
  description = "Network mode of the reader tasks: host or awsvpc. awsvpc gives each task its own ENI and security group, and needs monitoring_telemetry to send all signals through Pulse. Changing it replaces the target group."
  default     = "host"

  validation {
    condition     = contains(["host", "awsvpc"], var.network_mode)
    error_message = "network_mode must be host or awsvpc."
  }
}

variable "ecs_backlog_namespace" {
  type        = string
  description = "Deployment-specific CloudWatch namespace for ECS reader backlog. Null disables reporting."
  default     = null
}
