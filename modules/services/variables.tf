variable "braintrust_org_name" {
  type        = string
  description = "The name of your organization in Braintrust (e.g. acme.com)"
}

variable "deployment_name" {
  type        = string
  description = "Name of this deployment. Will be included in resource names"
}

variable "vpc_id" {
  type        = string
  description = "The ID of the VPC to deploy the services into"
}

variable "service_subnet_ids" {
  type        = list(string)
  description = "The subnet ids for the lambda functions that are the main braintrust service"
}

variable "postgres_username" {
  type        = string
  description = "The username of the postgres database"
}

variable "postgres_password" {
  type        = string
  description = "The password of the postgres database"
  sensitive   = true
}

variable "postgres_host" {
  type        = string
  description = "The host of the postgres database, optionally including the port. Format: host[:port]"
}

variable "postgres_port" {
  type        = number
  description = "The port of the postgres database"
  default     = 5432
}

variable "use_redis_replication_group" {
  type        = bool
  description = "When true, REDIS_URL is rendered with the rediss:// scheme and the auth token; otherwise a plaintext redis:// URL is used."
}

variable "redis_auth_token" {
  type        = string
  description = "Redis auth token, required when use_redis_replication_group is true. Null/empty for the legacy cluster."
  default     = null
  sensitive   = true
}

variable "redis_host" {
  type        = string
  description = "The host of the redis database"
}

variable "redis_port" {
  type        = string
  description = "The port of the redis database"
}

variable "use_quarantine_vpc" {
  type        = bool
  description = "Whether to use a quarantine VPC to allow running of user defined functions"
  default     = true
}


variable "quarantine_vpc_id" {
  type        = string
  description = "The ID of the quarantine VPC"
  default     = null
  validation {
    condition     = var.use_quarantine_vpc ? var.quarantine_vpc_id != null : true
    error_message = "Quarantine VPC ID is required when using quarantine VPC."
  }
}

variable "quarantine_vpc_private_subnets" {
  type        = list(string)
  description = "The private subnets of the quarantine VPC"
  default     = []
  validation {
    condition     = var.use_quarantine_vpc ? length(var.quarantine_vpc_private_subnets) == 3 : true
    error_message = "Quarantine VPC must have 3 private subnets."
  }
}

variable "enable_quarantine_pruner" {
  type        = bool
  description = "Deploy the hourly Lambda that deletes unreferenced versions of quarantine functions. Requires the quarantine VPC."
  default     = false
  validation {
    condition     = var.enable_quarantine_pruner ? var.use_quarantine_vpc : true
    error_message = "The quarantine pruner requires the quarantine VPC."
  }
}

variable "quarantine_pruner_mode" {
  type        = string
  description = "Quarantine pruner mode: off (runs and exits early), dry-run (logs what it would delete), or on (deletes). Note: QUARANTINE_PRUNER_MODE set for QuarantinePrunerFunction in extra_env_vars takes precedence over this variable. Ignored unless enable_quarantine_pruner is true."
  default     = "off"
  validation {
    condition     = contains(["off", "dry-run", "on"], var.quarantine_pruner_mode)
    error_message = "quarantine_pruner_mode must be one of: off, dry-run, on."
  }
}

variable "manage_lambda_permissions" {
  type        = bool
  description = "Write the Lambda permissions that let EventBridge invoke the scheduled functions. Set false when another owner writes the Lambda permissions. The root module sets it from create_iam. These permissions go away in the release after v8.0, together with the EventBridge rules they serve."
  default     = true
  nullable    = false
}

variable "brainstore_enabled" {
  type        = bool
  description = "Whether Brainstore is enabled"
  default     = true
}

variable "brainstore_hostname" {
  type        = string
  description = "Hostname for Brainstore"
  default     = ""
  validation {
    condition     = var.brainstore_enabled ? var.brainstore_hostname != null : true
    error_message = "Brainstore hostname is required when Brainstore is enabled."
  }
}

variable "brainstore_writer_hostname" {
  type        = string
  description = "Hostname for the dedicated Brainstore writer nodes, if enabled"
  default     = null
}

variable "brainstore_port" {
  type        = number
  description = "Port for Brainstore"
  default     = 4000
  validation {
    condition     = var.brainstore_enabled ? var.brainstore_port != null : true
    error_message = "Brainstore port is required when Brainstore is enabled."
  }
}

variable "brainstore_s3_bucket_name" {
  type        = string
  description = "Name of the Brainstore S3 bucket"
  default     = ""
  validation {
    condition     = var.brainstore_enabled ? var.brainstore_s3_bucket_name != null : true
    error_message = "Brainstore S3 bucket name is required when Brainstore is enabled."
  }
}

variable "run_draft_migrations" {
  type        = bool
  description = "Enable draft migrations for database schema updates"
  default     = false
}

variable "invoke_database_migrations" {
  type        = bool
  description = "Invoke MigrateDatabaseFunction during apply when its version changes. Set false to keep the function deployed and not call it. Apply does not migrate the database in that mode."
  default     = true
}

variable "enable_scheduled_jobs" {
  type        = bool
  description = "Enable the automation, billing, and catchup schedules. The functions stay deployed either way. Set false to create those schedules disabled, so nothing invokes the functions."
  default     = true
}


variable "kms_key_arn" {
  description = "KMS key ARN to use for encrypting resources. If not provided, the default AWS managed key is used. DO NOT change this after deployment. If you do, prior S3 objects will no longer be readable."
  type        = string
  default     = null
}

variable "brainstore_etl_batch_size" {
  type        = number
  description = "The batch size for the ETL process"
  default     = null
}

variable "brainstore_default" {
  type        = string
  description = "Whether to set Brainstore as the default rather than requiring users to opt-in via feature flag."
  default     = "force"
  validation {
    condition     = contains(["true", "false", "force"], var.brainstore_default)
    error_message = "brainstore_default must be true, false, or force."
  }
}


variable "lambda_version_tag_override" {
  description = "Optional override for the lambda version tag. If not provided, will use locked versions from VERSIONS.json"
  type        = string
  default     = null
}

variable "extra_env_vars" {
  type = object({
    BillingCron              = map(string)
    CatchupETL               = map(string)
    MigrateDatabaseFunction  = map(string)
    QuarantineWarmupFunction = map(string)
    AutomationCron           = map(string)
    QuarantinePrunerFunction = optional(map(string), {})
  })
  description = "Extra environment variables to set for services"
  default = {
    BillingCron              = {}
    CatchupETL               = {}
    MigrateDatabaseFunction  = {}
    QuarantineWarmupFunction = {}
    AutomationCron           = {}
    QuarantinePrunerFunction = {}
  }
}

variable "disable_billing_telemetry_aggregation" {
  description = "Disable billing telemetry aggregation. Do not set as true unless instructed by support."
  type        = bool
  default     = false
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

variable "billing_telemetry_log_level" {
  description = "Log level for billing telemetry. Defaults to 'error' if empty, or unspecified."
  type        = string
  default     = ""

  validation {
    condition     = var.billing_telemetry_log_level == "" || contains(["info", "warn", "error", "debug"], var.billing_telemetry_log_level)
    error_message = "billing_telemetry_log_level must be empty or one of: info, warn, error, debug"
  }
}

variable "code_bundle_bucket_arn" {
  type        = string
  description = "The ARN of the code bundle bucket"
}

variable "api_security_group_id" {
  type        = string
  description = "The ID of the security group for the API and other lambdas"
}

variable "automation_cron_role_arn" {
  type        = string
  description = "ARN of the AutomationCron execution role. Pass the automation_cron_role_arn output of modules/iam so the function waits for the role's policies."
}

variable "billing_cron_role_arn" {
  type        = string
  description = "ARN of the BillingCron execution role. Pass the billing_cron_role_arn output of modules/iam so the function waits for the role's policies."
}

variable "catchup_etl_role_arn" {
  type        = string
  description = "ARN of the CatchupETL execution role. Pass the catchup_etl_role_arn output of modules/iam so the function waits for the role's policies."
}

variable "automation_cron_schedule_role_arn" {
  type        = string
  description = "ARN of the role Scheduler assumes to invoke the AutomationCron function. Pass the automation_cron_schedule_role_arn output of modules/iam so the schedule waits for the role's invoke policy."
}

variable "billing_cron_schedule_role_arn" {
  type        = string
  description = "ARN of the role Scheduler assumes to invoke the BillingCron function. Pass the billing_cron_schedule_role_arn output of modules/iam so the schedule waits for the role's invoke policy."
}

variable "catchup_etl_schedule_role_arn" {
  type        = string
  description = "ARN of the role Scheduler assumes to invoke the CatchupETL function. Pass the catchup_etl_schedule_role_arn output of modules/iam so the schedule waits for the role's invoke policy."
}

variable "migrate_database_role_arn" {
  type        = string
  description = "ARN of the database migration function's execution role. Pass the migrate_database_role_arn output of modules/iam so the function waits for the role's policies."
}

variable "quarantine_pruner_role_arn" {
  type        = string
  description = "ARN of the quarantine pruner's execution role. Required when enable_quarantine_pruner is true. Pass the quarantine_pruner_role_arn output of modules/iam."
  default     = null
}

variable "quarantine_pruner_schedule_role_arn" {
  type        = string
  description = "ARN of the role Scheduler assumes to invoke the quarantine pruner function. Required when enable_quarantine_pruner is true. Pass the quarantine_pruner_schedule_role_arn output of modules/iam."
  default     = null

  validation {
    condition     = !var.enable_quarantine_pruner || var.quarantine_pruner_schedule_role_arn != null
    error_message = "quarantine_pruner_schedule_role_arn is required when enable_quarantine_pruner is true."
  }
}

variable "quarantine_warmup_role_arn" {
  type        = string
  description = "ARN of the quarantine warmup function's execution role. Required when use_quarantine_vpc is true. Pass the quarantine_warmup_role_arn output of modules/iam."
  default     = null
}

variable "quarantine_warmup_on_role_change" {
  type        = bool
  default     = false
  nullable    = false
  description = "Reinvoke quarantine warmup when the quarantine execution role changes during IAM cutover. Keep enabled throughout cutover."
}

variable "quarantine_function_role_arn" {
  type        = string
  description = "The ARN of the IAM role used by quarantined Lambda functions"
  default     = null
}

variable "quarantine_lambda_security_group_id" {
  type        = string
  description = "The ID of the security group for quarantine Lambda functions"
  default     = null
}

variable "function_tools_secret_key" {
  type        = string
  description = "The function tools encryption key used for environment variables"
  sensitive   = true
}

variable "service_token_secret_key" {
  type        = string
  description = "The service token encryption key or JSON keyring. Defaults to function_tools_secret_key."
  sensitive   = true
  default     = null
}

variable "custom_tags" {
  description = "Custom tags to apply to all created resources"
  type        = map(string)
  default     = {}
}

variable "internal_observability_api_key" {
  description = "Datadog API key for Lambda observability. When set, enables Datadog tracing on Lambda functions."
  type        = string
  default     = null
  sensitive   = true
}

variable "internal_observability_env_name" {
  description = "Environment name for Datadog observability (e.g., prod, staging)."
  type        = string
  default     = ""
}

variable "internal_observability_region" {
  description = "Datadog region for observability (e.g., us5, us1, eu1)."
  type        = string
  default     = "us5"
}

variable "internal_observability_trace_disabled_plugins" {
  description = "Datadog trace plugins to disable for internal observability."
  type        = string
  default     = ""
}

variable "brainstore_deployment_id" {
  description = "Dependency on the completed Brainstore deployment."
  type        = string
  default     = null
}

