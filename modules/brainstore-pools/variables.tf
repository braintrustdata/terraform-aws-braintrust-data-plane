variable "deployment_name" {
  type        = string
  description = "Name of this deployment. Will be included in resource names."
}

variable "custom_tags" {
  type        = map(string)
  description = "Tags to apply to created resources."
  default     = {}
}

variable "kms_key_arn" {
  type        = string
  description = "KMS key ARN for EBS volumes, logs, and the Secrets Manager secrets the tasks read."
}

variable "permissions_boundary_arn" {
  type        = string
  description = "ARN of the IAM permissions boundary to apply to the pool task execution role."
  default     = null
}

variable "brainstore_iam_role_name" {
  type        = string
  description = "Name of the Brainstore IAM role, shared with the Brainstore EC2 instances. Used for the pool hosts' instance profile and as the reader task role. It must trust ecs-tasks.amazonaws.com and have AmazonEC2ContainerServiceforEC2Role."
}

variable "brainstore_iam_role_arn" {
  type        = string
  description = "ARN of the Brainstore IAM role (see brainstore_iam_role_name)."
}

variable "vpc_id" {
  type        = string
  description = "VPC ID for the pools ALB and hosts."
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "Private subnet IDs for the pools ALB and the pool host ASGs."

  validation {
    condition     = length(var.private_subnet_ids) >= 2 && length(distinct(var.private_subnet_ids)) == length(var.private_subnet_ids)
    error_message = "private_subnet_ids must contain at least 2 unique subnet IDs."
  }
}

variable "authorized_security_groups" {
  type        = map(string)
  description = "Security groups authorized to reach the pools ALB on port 4000 (e.g. API)."
  default     = {}
}

variable "brainstore_instance_security_group_id" {
  type        = string
  description = "Shared Brainstore instance security group. Pool hosts join it so the database, Redis, and API accept them like Brainstore EC2 instances."
}

variable "benchmark_runner_image" {
  type        = string
  default     = null
  description = "Digest-pinned ARM64 benchmark runner image. Null leaves benchmarks disabled."
}

variable "max_instances_per_size" {
  type        = number
  description = "Maximum number of hosts in each pool size ASG. All pools of a size share it, and rolling deployments briefly need up to twice a pool's hosts."
  default     = 8

  validation {
    condition     = var.max_instances_per_size >= 1
    error_message = "max_instances_per_size must be at least 1."
  }
}

variable "alb_count" {
  type        = number
  description = "Number of internal pool ALBs. Each holds about 99 pools. Lowering it deletes the highest-numbered ALBs and the pool routes on them."
  default     = 1

  validation {
    condition     = var.alb_count >= 1 && var.alb_count <= 99 && floor(var.alb_count) == var.alb_count
    error_message = "alb_count must be a whole number from 1 to 99."
  }
}

variable "alb_idle_timeout" {
  type        = number
  description = "Idle timeout in seconds for the pools ALB."
  default     = 900

  validation {
    condition     = var.alb_idle_timeout >= 1 && var.alb_idle_timeout <= 4000
    error_message = "alb_idle_timeout must be between 1 and 4000 seconds."
  }
}

variable "alb_client_keep_alive" {
  type        = number
  description = "Client keep-alive duration in seconds for the pools ALB."
  default     = 3600

  validation {
    condition     = var.alb_client_keep_alive >= 60 && var.alb_client_keep_alive <= 604800
    error_message = "alb_client_keep_alive must be between 60 and 604800 seconds."
  }
}

variable "log_retention_days" {
  type        = number
  description = "CloudWatch log retention days for pool container logs."
  default     = 14
}

variable "brainstore_version" {
  type        = string
  description = "Brainstore image tag for the base pool task definitions."
}

variable "braintrust_api_url" {
  type        = string
  description = "Internal API URL. Pool readers use it for BRAINTRUST_API_URL and BRAINSTORE_AI_PROXY_URL, like Brainstore EC2 instances in ECS mode."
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
  description = "Extra non-secret environment variables for the pool Brainstore readers."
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
    error_message = "Do not set secret-shaped keys in extra_env_vars."
  }
}

variable "extra_secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  description = "Extra ECS secrets for the pool Brainstore readers. valueFrom is a Secrets Manager ARN, optionally with :json-key:stage:version-id. The secret must use the deployment KMS key or the default Secrets Manager key."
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
  description = "Version ID of the Postgres URL secret. Pinned in the task definitions."
}

variable "redis_url_secret_arn" {
  type        = string
  description = "Secrets Manager ARN of the Redis URL."
}

variable "redis_url_secret_version_id" {
  type        = string
  description = "Version ID of the Redis URL secret. Pinned in the task definitions."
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
  description = "Version ID of the Brainstore license key secret. Pinned in the task definitions."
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

variable "ecs_backlog_namespace" {
  type        = string
  description = "Deployment-specific CloudWatch namespace for ECS reader backlog. Null disables reporting."
  default     = null
}

variable "version_tag" {
  type        = string
  description = "Release tag of the API, used to find the BrainstorePoolDeployment Lambda artifact."
}

variable "lambda_security_group_id" {
  type        = string
  description = "Security group for the pool Lambdas. It must reach Postgres."
}

variable "database_migration_id" {
  type        = string
  description = "Completion ID of the database migration. The pool Lambdas wait for it."
}

variable "postgres_username" {
  type      = string
  sensitive = true
}

variable "postgres_password" {
  type      = string
  sensitive = true
}

variable "postgres_host" {
  type = string
}

variable "postgres_port" {
  type = number
}

variable "service_token_secret_key" {
  type        = string
  description = "SERVICE_TOKEN_SECRET_KEY for the pool cron."
  sensitive   = true
}
