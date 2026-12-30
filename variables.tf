locals {
  # Lookup and choose an AZ if not provided
  private_subnet_1_az = var.private_subnet_1_az != null ? var.private_subnet_1_az : data.aws_availability_zones.available.names[0]
  private_subnet_2_az = var.private_subnet_2_az != null ? var.private_subnet_2_az : data.aws_availability_zones.available.names[1]
  private_subnet_3_az = var.private_subnet_3_az != null ? var.private_subnet_3_az : data.aws_availability_zones.available.names[2]
  public_subnet_1_az  = var.public_subnet_1_az != null ? var.public_subnet_1_az : data.aws_availability_zones.available.names[0]

  # Lookup and choose an AZ if not provided for Quarantine VPC
  quarantine_private_subnet_1_az = var.quarantine_private_subnet_1_az != null ? var.quarantine_private_subnet_1_az : data.aws_availability_zones.available.names[0]
  quarantine_private_subnet_2_az = var.quarantine_private_subnet_2_az != null ? var.quarantine_private_subnet_2_az : data.aws_availability_zones.available.names[1]
  quarantine_private_subnet_3_az = var.quarantine_private_subnet_3_az != null ? var.quarantine_private_subnet_3_az : data.aws_availability_zones.available.names[2]
  quarantine_public_subnet_1_az  = var.quarantine_public_subnet_1_az != null ? var.quarantine_public_subnet_1_az : data.aws_availability_zones.available.names[0]
}

variable "braintrust_org_name" {
  type        = string
  description = "The name of your organization in Braintrust (e.g. acme.com)"
}

variable "primary_org_name" {
  type        = string
  default     = ""
  description = "Required when braintrust_org_name is empty or \"*\". Used to authorize self-hosted service-token management."
  validation {
    condition     = !contains(["", "*"], trimspace(var.braintrust_org_name)) || trimspace(var.primary_org_name) != ""
    error_message = "Set primary_org_name when braintrust_org_name is empty or \"*\"; self-hosted service-token management needs a primary organization."
  }
}

variable "allowed_org_ids" {
  type        = string
  default     = ""
  description = "Optional comma-separated Braintrust Org ID allowlist. Use Braintrust Org IDs, not org names; for example: \"00000000-0000-4000-8000-000000000001,00000000-0000-4000-8000-000000000002\". If braintrust_org_name is a specific name, include that org's Braintrust Org ID here for forward compatibility."
  validation {
    condition     = var.allowed_org_ids == "" || can(regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(,[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})*$", var.allowed_org_ids))
    error_message = "allowed_org_ids must be empty or a comma-separated list of Braintrust Org UUIDs without spaces, for example: \"00000000-0000-4000-8000-000000000001,00000000-0000-4000-8000-000000000002\"."
  }
}

variable "btql_audit_logs_strict_org_ids" {
  description = "Braintrust Org UUIDs for which BTQL query.read audit logging is enabled in strict mode. Strict mode writes audit rows before returning query results. Mutually exclusive with btql_audit_logs_best_effort_org_ids."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.btql_audit_logs_strict_org_ids) == length(distinct(var.btql_audit_logs_strict_org_ids))
    error_message = "btql_audit_logs_strict_org_ids must not contain duplicate org UUIDs."
  }

  validation {
    condition     = alltrue([for org_id in var.btql_audit_logs_strict_org_ids : can(regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$", org_id))])
    error_message = "btql_audit_logs_strict_org_ids must contain only Braintrust Org UUIDs."
  }
}

variable "btql_audit_logs_best_effort_org_ids" {
  description = "Braintrust Org UUIDs for which BTQL query.read audit logging is enabled in best-effort mode. Best-effort mode writes audit rows asynchronously and logs failures. Mutually exclusive with btql_audit_logs_strict_org_ids."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.btql_audit_logs_strict_org_ids) == 0 || length(var.btql_audit_logs_best_effort_org_ids) == 0
    error_message = "Set either btql_audit_logs_strict_org_ids or btql_audit_logs_best_effort_org_ids, not both."
  }

  validation {
    condition     = length(var.btql_audit_logs_best_effort_org_ids) == length(distinct(var.btql_audit_logs_best_effort_org_ids))
    error_message = "btql_audit_logs_best_effort_org_ids must not contain duplicate org UUIDs."
  }

  validation {
    condition     = alltrue([for org_id in var.btql_audit_logs_best_effort_org_ids : can(regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$", org_id))])
    error_message = "btql_audit_logs_best_effort_org_ids must contain only Braintrust Org UUIDs."
  }
}

variable "deployment_name" {
  type        = string
  default     = "braintrust"
  description = "Name of this Braintrust deployment. Will be included in tags and prefixes in resources names. Lowercase letter, numbers, and hyphens only. If you want multiple deployments in your same AWS account, use a unique name for each deployment."
  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.deployment_name))
    error_message = "The deployment_name must contain only lowercase letters, numbers and hyphens in order to be compatible with AWS resource naming restrictions."
  }
  validation {
    condition     = length(var.deployment_name) <= 18
    error_message = "The deployment_name must be 18 characters or less."
  }
}

variable "kms_key_arn" {
  description = "Existing KMS key ARN to use for encrypting resources. If not provided, a new key will be created. DO NOT change this after deployment. If you do, it will attempt to destroy your DB and prior S3 objects will no longer be readable."
  type        = string
  default     = ""
}

variable "enable_kms_key_freeze" {
  type        = bool
  description = "Fail any plan whose configuration changes the module-created KMS key or alias after this is turned on. Also fail a plan when the key is scheduled for deletion. Turn it on in an apply after the one that creates the key, and on an existing stack after the v8 upgrade, against a plan with no key or alias changes. If a plan fails reading alias/braintrust/<deployment_name> with this on, either the key doesn't exist yet, so turn this on in a later apply, or the alias was deleted; check the key's state before turning this off (see MIGRATION_V8.md). Not supported with kms_key_arn, because the module doesn't manage a caller's key. See MIGRATION_V8.md."
  default     = false

  validation {
    condition     = !var.enable_kms_key_freeze || var.kms_key_arn == ""
    error_message = "enable_kms_key_freeze protects the module-created KMS key, and kms_key_arn is set, so there is no module-created key to protect. Leave enable_kms_key_freeze off when you supply your own key."
  }
}

variable "additional_kms_key_policies" {
  description = "Additional IAM policy statements to append to the generated KMS key."
  type        = list(any)
  default     = []
  validation {
    condition     = length(var.additional_kms_key_policies) == 0 || var.kms_key_arn == ""
    error_message = "additional_kms_key_policies can only be used with a generated KMS key"
  }
}

## NETWORKING
variable "create_vpc" {
  type        = bool
  default     = true
  description = "Whether to create a new VPC. If false, existing VPC details must be provided."
}

variable "create_ssm_vpc_endpoints" {
  type        = bool
  default     = true
  description = "Create SSM interface endpoints in the main VPC when create_vpc and enable_brainstore_ec2_ssm are true. Set false to use customer-managed endpoints or another network path to SSM without disabling Brainstore SSM access. Does not affect Secrets Manager, S3, or quarantine endpoints."
}

variable "create_secrets_manager_vpc_endpoint" {
  type        = bool
  default     = true
  description = "Create a Secrets Manager interface endpoint with Private DNS in all three main VPC private subnets. Only applies when create_vpc is true; does not create an endpoint in quarantine or an existing VPC. Adds interface endpoint charges and routes the standard regional Secrets Manager hostname through the endpoint for callers using VPC DNS. Set false to opt out."
}

variable "vpc_cidr" {
  type        = string
  default     = "10.175.0.0/21"
  description = "CIDR block for the VPC (only used when create_vpc is true)"
}

variable "vpc_api_task_secondary_cidr" {
  type        = string
  default     = null
  description = "Optional private /19 IPv4 CIDR for three dedicated /21 ECS API task subnets in the managed main VPC."

  validation {
    condition = var.vpc_api_task_secondary_cidr == null ? true : (
      can(regex("^(10[.]|172[.](1[6-9]|2[0-9]|3[01])[.]|192[.]168[.]).+/19$", var.vpc_api_task_secondary_cidr)) &&
      try(cidrsubnet(var.vpc_api_task_secondary_cidr, 0, 0) == var.vpc_api_task_secondary_cidr, false)
    )
    error_message = "vpc_api_task_secondary_cidr must be a canonical RFC 1918 IPv4 /19."
  }

  validation {
    condition     = var.create_vpc || var.vpc_api_task_secondary_cidr == null
    error_message = "vpc_api_task_secondary_cidr requires a module-managed VPC (create_vpc = true)."
  }
}

# Existing VPC variables (only used when create_vpc is false)
variable "existing_vpc_id" {
  type        = string
  default     = null
  description = "ID of existing VPC to use (required when create_vpc is false)"
  validation {
    condition     = var.create_vpc || var.existing_vpc_id != null
    error_message = "existing_vpc_id is required when create_vpc is false."
  }
}

variable "existing_private_subnet_1_id" {
  type        = string
  default     = null
  description = "ID of existing private subnet 1 (required when create_vpc is false)"
  validation {
    condition     = var.create_vpc || var.existing_private_subnet_1_id != null
    error_message = "existing_private_subnet_1_id is required when create_vpc is false."
  }
}

variable "existing_private_subnet_2_id" {
  type        = string
  default     = null
  description = "ID of existing private subnet 2 (required when create_vpc is false)"
  validation {
    condition     = var.create_vpc || var.existing_private_subnet_2_id != null
    error_message = "existing_private_subnet_2_id is required when create_vpc is false."
  }
}

variable "existing_private_subnet_3_id" {
  type        = string
  default     = null
  description = "ID of existing private subnet 3 (required when create_vpc is false)"
  validation {
    condition     = var.create_vpc || var.existing_private_subnet_3_id != null
    error_message = "existing_private_subnet_3_id is required when create_vpc is false."
  }
}

variable "existing_public_subnet_1_id" {
  type        = string
  default     = null
  description = "ID of existing public subnet 1 (required when create_vpc is false)"
  validation {
    condition     = var.create_vpc || var.existing_public_subnet_1_id != null
    error_message = "existing_public_subnet_1_id is required when create_vpc is false."
  }
}

variable "private_subnet_1_az" {
  type        = string
  default     = null
  description = "Availability zone for the first private subnet. Leave blank to choose the first available zone"
}

variable "private_subnet_2_az" {
  type        = string
  default     = null
  description = "Availability zone for the first private subnet. Leave blank to choose the second available zone"
}

variable "private_subnet_3_az" {
  type        = string
  default     = null
  description = "Availability zone for the third private subnet. Leave blank to choose the third available zone"
}

variable "public_subnet_1_az" {
  type        = string
  default     = null
  description = "Availability zone for the public subnet. Leave blank to choose the first available zone"
}

variable "enable_quarantine_vpc" {
  type        = bool
  description = "Enable the Quarantine VPC to run user defined functions in an isolated environment. If disabled, user defined functions will not be available."
  default     = true
}

variable "quarantine_vpc_cidr" {
  type        = string
  default     = "10.175.8.0/21"
  description = "CIDR block for the Quarantined VPC. Used when creating a new quarantine VPC. When using existing_quarantine_vpc_id, set this to the real quarantine CIDR for documentation/ops clarity; PrivateLink quarantine→gateway does not open the gateway ALB to this CIDR (NLB SG only)."
}

# Existing Quarantine VPC variables (when provided, uses existing VPC instead of creating one)
variable "existing_quarantine_vpc_id" {
  type        = string
  default     = null
  description = "ID of existing Quarantine VPC to use. If provided, the quarantine VPC will not be created."
}

variable "existing_quarantine_private_subnet_1_id" {
  type        = string
  default     = null
  description = "ID of existing Quarantine private subnet 1 (required when existing_quarantine_vpc_id is provided)"
  validation {
    condition     = var.existing_quarantine_vpc_id == null || var.existing_quarantine_private_subnet_1_id != null
    error_message = "existing_quarantine_private_subnet_1_id is required when existing_quarantine_vpc_id is provided."
  }
}

variable "existing_quarantine_private_subnet_2_id" {
  type        = string
  default     = null
  description = "ID of existing Quarantine private subnet 2 (required when existing_quarantine_vpc_id is provided)"
  validation {
    condition     = var.existing_quarantine_vpc_id == null || var.existing_quarantine_private_subnet_2_id != null
    error_message = "existing_quarantine_private_subnet_2_id is required when existing_quarantine_vpc_id is provided."
  }
}

variable "existing_quarantine_private_subnet_3_id" {
  type        = string
  default     = null
  description = "ID of existing Quarantine private subnet 3 (required when existing_quarantine_vpc_id is provided)"
  validation {
    condition     = var.existing_quarantine_vpc_id == null || var.existing_quarantine_private_subnet_3_id != null
    error_message = "existing_quarantine_private_subnet_3_id is required when existing_quarantine_vpc_id is provided."
  }
}

variable "quarantine_private_subnet_1_az" {
  type        = string
  default     = null
  description = "Availability zone for the first private subnet. Leave blank to choose the first available zone"
}

variable "quarantine_private_subnet_2_az" {
  type        = string
  default     = null
  description = "Availability zone for the first private subnet. Leave blank to choose the second available zone"
}

variable "quarantine_private_subnet_3_az" {
  type        = string
  default     = null
  description = "Availability zone for the third private subnet. Leave blank to choose the third available zone"
}

variable "quarantine_public_subnet_1_az" {
  type        = string
  default     = null
  description = "Availability zone for the public subnet. Leave blank to choose the first available zone"
}

variable "enable_quarantine_pruner" {
  type        = bool
  description = "Deploy an hourly Lambda that deletes unreferenced versions of quarantine functions. Requires enable_quarantine_vpc. Not created in external EKS mode."
  default     = false
  validation {
    condition     = var.enable_quarantine_pruner ? var.enable_quarantine_vpc : true
    error_message = "enable_quarantine_pruner requires enable_quarantine_vpc = true."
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

# VPC Flow Logs (only applied to VPCs this module creates)
variable "main_vpc_flow_log" {
  description = <<-EOT
    VPC Flow Logs configuration for the main VPC. Only applied when create_vpc is true.
    Disabled by default. When enabled, a destination is required:
      - destination_type = "s3": set destination_arn to your S3 bucket ARN, or leave it null to have
        the module create a dedicated S3 bucket. A customer-provided bucket must already allow
        delivery.logs.amazonaws.com to s3:PutObject and s3:GetBucketAcl (see README).
      - destination_type = "cloud-watch-logs": set destination_arn to your CloudWatch log group ARN
        (bare log-group ARN, without a trailing :*), or leave it null to have the module create one.
    traffic_type may be ALL, ACCEPT, or REJECT.
    retention_in_days applies to a module-managed CloudWatch log group and to lifecycle
    expiration on a module-managed S3 bucket (0 = never expire / skip S3 expiration).
    A customer-provided destination is unmanaged.
    Module-managed destinations are encrypted with the data-plane KMS key unless you set kms_key_arn
    to a different CMK (S3: delivery.logs.amazonaws.com; CloudWatch: logs.<region>.amazonaws.com).
    The managed S3 bucket does not set force_destroy. After objects exist, disable/destroy fails
    with BucketNotEmpty until you empty the bucket or remove it from Terraform state. A full
    stack destroy must also preserve the encrypting KMS key (see README).
  EOT
  type = object({
    enabled                  = optional(bool, false)
    traffic_type             = optional(string, "ALL")
    destination_type         = optional(string, "s3")
    destination_arn          = optional(string, null)
    max_aggregation_interval = optional(number, 600)
    log_format               = optional(string, null)
    retention_in_days        = optional(number, 365)
    kms_key_arn              = optional(string, null)
  })
  default = {}

  validation {
    condition     = contains(["ALL", "ACCEPT", "REJECT"], var.main_vpc_flow_log.traffic_type)
    error_message = "main_vpc_flow_log.traffic_type must be one of ALL, ACCEPT, or REJECT."
  }
  validation {
    condition     = contains(["s3", "cloud-watch-logs"], var.main_vpc_flow_log.destination_type)
    error_message = "main_vpc_flow_log.destination_type must be either \"s3\" or \"cloud-watch-logs\"."
  }
  validation {
    condition     = contains([60, 600], var.main_vpc_flow_log.max_aggregation_interval)
    error_message = "main_vpc_flow_log.max_aggregation_interval must be either 60 or 600 seconds."
  }
  validation {
    condition = var.main_vpc_flow_log.destination_type != "cloud-watch-logs" ? (
      var.main_vpc_flow_log.retention_in_days >= 0
      ) : contains([
        0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180,
        365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653
    ], var.main_vpc_flow_log.retention_in_days)
    error_message = "main_vpc_flow_log.retention_in_days must be >= 0 for S3, or a valid CloudWatch Logs retention value (0 = never expire) for cloud-watch-logs."
  }
}

variable "quarantine_vpc_flow_log" {
  description = <<-EOT
    VPC Flow Logs configuration for the quarantine VPC. Only applied when the quarantine VPC is created
    by this module (enable_quarantine_vpc is true and no existing_quarantine_vpc_id is provided).
    Same shape and behavior as main_vpc_flow_log.
  EOT
  type = object({
    enabled                  = optional(bool, false)
    traffic_type             = optional(string, "ALL")
    destination_type         = optional(string, "s3")
    destination_arn          = optional(string, null)
    max_aggregation_interval = optional(number, 600)
    log_format               = optional(string, null)
    retention_in_days        = optional(number, 365)
    kms_key_arn              = optional(string, null)
  })
  default = {}

  validation {
    condition     = contains(["ALL", "ACCEPT", "REJECT"], var.quarantine_vpc_flow_log.traffic_type)
    error_message = "quarantine_vpc_flow_log.traffic_type must be one of ALL, ACCEPT, or REJECT."
  }
  validation {
    condition     = contains(["s3", "cloud-watch-logs"], var.quarantine_vpc_flow_log.destination_type)
    error_message = "quarantine_vpc_flow_log.destination_type must be either \"s3\" or \"cloud-watch-logs\"."
  }
  validation {
    condition     = contains([60, 600], var.quarantine_vpc_flow_log.max_aggregation_interval)
    error_message = "quarantine_vpc_flow_log.max_aggregation_interval must be either 60 or 600 seconds."
  }
  validation {
    condition = var.quarantine_vpc_flow_log.destination_type != "cloud-watch-logs" ? (
      var.quarantine_vpc_flow_log.retention_in_days >= 0
      ) : contains([
        0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180,
        365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653
    ], var.quarantine_vpc_flow_log.retention_in_days)
    error_message = "quarantine_vpc_flow_log.retention_in_days must be >= 0 for S3, or a valid CloudWatch Logs retention value (0 = never expire) for cloud-watch-logs."
  }
}

## Database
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
  default     = 12000
}

variable "postgres_storage_throughput" {
  description = "Throughput for the RDS instance. Only applicable if storage_type is gp3. For gp3 storage with PostgreSQL, throughput can only be specified when storage size is >= 400GB."
  type        = number
  default     = 500
}

variable "postgres_version" {
  description = "PostgreSQL engine version for the RDS instance."
  type        = string
  default     = "15"
}

variable "postgres_parameters" {
  description = <<-EOT
    Additional or overriding parameters for the RDS parameter group, keyed by
    parameter name. Values use the parameter's RDS units. Static parameters
    need apply_method = "pending-reboot" and take effect after a reboot.
  EOT
  type = map(object({
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default = {}
}

variable "postgres_connection_override" {
  description = <<-EOT
    Optional PostgreSQL connection override. Omitted fields continue using the
    module-managed database values. The credentials secret must contain JSON
    fields named "username" and "password". If encrypted with a customer-managed
    KMS key, it must use kms_key_arn.
  EOT
  type = object({
    host                   = optional(string)
    credentials_secret_arn = optional(string)
  })
  default = null

  validation {
    condition = var.postgres_connection_override == null || try(
      var.postgres_connection_override.host != null || var.postgres_connection_override.credentials_secret_arn != null,
      false,
    )
    error_message = "postgres_connection_override must specify host, credentials_secret_arn, or both."
  }

  validation {
    condition = var.postgres_connection_override == null || try(
      var.postgres_connection_override.host == null || try(trimspace(var.postgres_connection_override.host), "") != "",
      false,
    )
    error_message = "postgres_connection_override.host must be null or a non-empty string."
  }

  validation {
    condition = var.postgres_connection_override == null || try(
      var.postgres_connection_override.credentials_secret_arn == null || try(trimspace(var.postgres_connection_override.credentials_secret_arn), "") != "",
      false,
    )
    error_message = "postgres_connection_override.credentials_secret_arn must be null or a non-empty string."
  }

  validation {
    condition     = var.postgres_connection_override == null || var.create_database
    error_message = "postgres_connection_override requires create_database. Set existing_postgres_connection when create_database is false."
  }
}

variable "create_database" {
  type        = bool
  description = <<-EOT
    Whether this module creates and manages the Postgres RDS instance. The default is true.
    Set to false on a new deployment to use a caller-provided instance via existing_postgres_connection.
    Switching to false on a managed deployment plans to delete the database and its supporting resources.
    RDS deletion protection does not protect the credentials and URL secrets or ingress rules.
    Schema migrations run independently. See the README for both migration controls.
    With create_database = false, the module creates no RDS instance, subnet group, parameter group, security group, or credentials secret.
    It does not modify the existing instance, its password, its parameter group, or its security groups.
    The caller allows this module's API and Brainstore security groups to reach that instance.
    postgres_connection_override applies only when this module creates the database, for example to point services at an RDS proxy in front of that instance.
  EOT
  default     = true
}

variable "existing_postgres_connection" {
  description = <<-EOT
    Caller-provided Postgres endpoint and credentials secret, required when create_database is false.
    The secret must contain JSON fields named "username" and "password".
    credentials_kms_key_arn is the customer-managed key encrypting that secret, when it is not the default Secrets Manager key.
    The module reads the secret and writes a connection URL secret of its own. It does not write a new version of the caller secret.
  EOT
  type = object({
    host                    = string
    port                    = optional(number, 5432)
    credentials_secret_arn  = string
    credentials_kms_key_arn = optional(string)
  })
  default = null

  validation {
    condition     = var.create_database ? var.existing_postgres_connection == null : var.existing_postgres_connection != null
    error_message = "existing_postgres_connection is required when create_database is false, and must be null when create_database is true."
  }

  validation {
    condition     = var.existing_postgres_connection == null || try(trimspace(var.existing_postgres_connection.host), "") != ""
    error_message = "existing_postgres_connection.host must be a non-empty string."
  }

  validation {
    condition = var.existing_postgres_connection == null || (
      try(var.existing_postgres_connection.port, 0) == floor(try(var.existing_postgres_connection.port, 0)) &&
      try(var.existing_postgres_connection.port, 0) >= 1 &&
      try(var.existing_postgres_connection.port, 0) <= 65535
    )
    error_message = "existing_postgres_connection.port must be an integer between 1 and 65535."
  }

  validation {
    condition     = var.existing_postgres_connection == null ? true : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[0-9]{12}:secret:.+$", try(var.existing_postgres_connection.credentials_secret_arn, "")))
    error_message = "existing_postgres_connection.credentials_secret_arn must be a Secrets Manager secret ARN."
  }

  validation {
    condition     = try(var.existing_postgres_connection.credentials_kms_key_arn, null) == null ? true : can(regex("^arn:aws[a-zA-Z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-zA-Z-]+$", var.existing_postgres_connection.credentials_kms_key_arn))
    error_message = "existing_postgres_connection.credentials_kms_key_arn must be a complete KMS key ARN."
  }
}

variable "postgres_multi_az" {
  description = "Specifies if the RDS instance is multi-AZ. Increases cost but provides higher availability. Recommended for production environments."
  type        = bool
  default     = false
}

variable "postgres_auto_minor_version_upgrade" {
  description = "Indicates that minor engine upgrades will be applied automatically to the DB instance during the maintenance window. When true you will have to set your postgres_version to only the major number or you will see drift. e.g. '15' instead of '15.7'"
  type        = bool
  default     = true
}

variable "database_subnet_ids" {
  type        = list(string)
  description = "Optional list of subnet IDs for the database. If not provided, uses the main VPC's private subnets."
  default     = null
}

variable "database_authorized_security_groups" {
  type        = map(string)
  description = "Map of security group names to their IDs that are authorized to access the RDS instance. Format: { name = <security_group_id> }"
  default     = {}
}

variable "existing_database_subnet_group_name" {
  type        = string
  description = "Optionally re-use an existing database subnet group. If not provided, a new subnet group will be created which is the default and preferred behavior."
  default     = null
}

variable "postgres_backup_retention_period" {
  description = "Number of days to retain automated RDS backups."
  type        = number
  default     = 14
}

variable "postgres_backup_window" {
  description = "The daily time range (in UTC) during which automated RDS backups are created. Format: hh24:mi-hh24:mi."
  type        = string
  default     = "00:00-00:30"
}

variable "postgres_apply_immediately" {
  description = "When true, RDS applies eligible changes immediately instead of during the next maintenance window. This includes queued modifications and can cause downtime."
  type        = bool
  default     = false
}

variable "postgres_maintenance_window" {
  description = "The weekly time range (in UTC) during which system maintenance can occur. Format: ddd:hh24:mi-ddd:hh24:mi. Default is Mon 08:00-11:00 UTC (12am-3am PST)."
  type        = string
  default     = "Mon:08:00-Mon:11:00"
}

variable "DANGER_disable_database_deletion_protection" {
  type        = bool
  description = "Disable deletion protection for the database. Do not disable this unless you fully intend to destroy the database."
  default     = false
}

## Redis
variable "create_redis" {
  type        = bool
  description = "Whether this module creates and manages ElastiCache Redis (the default). Set to false to use an existing Redis endpoint for cache and Brainstore transaction ids via existing_redis_host and existing_redis_port. The module then creates no ElastiCache cluster, replication group, subnet group, security group, or ingress rules. It still stores redis://host:port in the Redis URL secret so API, gateway, Brainstore, and Lambda clients keep one connection string. This module does not modify the existing Redis security group. Allow TCP on existing_redis_port from api_security_group_id (API tasks and service Lambdas), brainstore_security_group_id, and gateway_task_security_group_id. When Loop is enabled, also allow loop_runtime_task_security_group_id. When support shell access is enabled, also allow remote_support_security_group_id. Set this to false only on a new stack's first apply. Setting it to false on a stack that already applied the module Redis destroys that cluster. This module does not import an existing cluster."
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

variable "existing_elasticache_subnet_group_name" {
  type        = string
  default     = null
  description = "Existing ElastiCache subnet group name to use for either Redis mode. Must belong to the data plane VPC. When null, the module creates a subnet group from the private subnets. Changing the subnet group name on an existing Redis deployment replaces Redis. Must be null when create_redis is false."

  validation {
    condition     = var.existing_elasticache_subnet_group_name == null ? true : trimspace(var.existing_elasticache_subnet_group_name) != ""
    error_message = "existing_elasticache_subnet_group_name must be null or a non-empty subnet group name."
  }

  validation {
    condition     = var.create_redis || var.existing_elasticache_subnet_group_name == null
    error_message = "existing_elasticache_subnet_group_name must be null when create_redis is false."
  }
}

variable "use_redis_replication_group" {
  description = "Use an ElastiCache replication group instead of the legacy single-node ElastiCache cluster. Existing deployments should leave this false until following the documented Redis migration procedure. Must be false when create_redis is false. An existing Redis endpoint is a plaintext redis://host:port URL."
  type        = bool
  default     = false

  validation {
    condition     = var.create_redis || !var.use_redis_replication_group
    error_message = "use_redis_replication_group must be false when create_redis is false. An existing Redis endpoint is a plaintext redis://host:port URL."
  }
}

variable "redis_instance_type" {
  description = "Instance type for the Redis cluster"
  type        = string
  default     = "cache.r7g.large"
}

variable "redis_engine" {
  description = "ElastiCache engine for Redis-compatible caching. Valid values: redis, valkey. Valkey requires use_redis_replication_group = true. Changing an existing replication group from redis to valkey upgrades it in place; see the README before changing it."
  type        = string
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
  description = "ElastiCache engine version. When redis_engine is valkey, set a Valkey version such as 8.2."
  type        = string
  default     = "7.0"
}

variable "redis_authorized_security_groups" {
  type        = map(string)
  description = "Map of security group names to their IDs that are authorized to access the Redis instance. Format: { name = <security_group_id> }"
  default     = {}
}

variable "redis_apply_immediately" {
  description = "Apply Redis changes immediately instead of during the maintenance window"
  type        = bool
  default     = false
}
## Services

variable "container_insights" {
  description = "CloudWatch Container Insights setting for the ECS cluster. Valid values: enabled, disabled, enhanced."
  type        = string
  default     = "enabled"

  validation {
    condition     = contains(["enabled", "disabled", "enhanced"], var.container_insights)
    error_message = "container_insights must be one of: enabled, disabled, enhanced."
  }
}

variable "ai_gateway_version_override" {
  type        = string
  description = "Optional Gateway image tag override. If unset, uses modules/gateway-ecs/VERSIONS.json. Don't set this unless instructed by Braintrust."
  default     = null

  validation {
    condition     = var.ai_gateway_version_override == null || var.ai_gateway_version_override != ""
    error_message = "ai_gateway_version_override must be null or a non-empty string."
  }
}

variable "ai_gateway_cpu" {
  description = "CPU units for the gateway ECS task definition"
  type        = number
  default     = 2048
}

variable "ai_gateway_memory" {
  description = "Memory in MiB for the gateway ECS task definition"
  type        = number
  default     = 8192
}

variable "ai_gateway_min_capacity" {
  description = "Minimum task count for the gateway ECS service"
  type        = number
  default     = 2

  validation {
    condition     = !local.create_ai_gateway || var.ai_gateway_min_capacity >= 1
    error_message = "ai_gateway_min_capacity must be at least 1. API services, Loop, and CloudFront /v1/proxy route through the private gateway."
  }
}

variable "ai_gateway_max_capacity" {
  description = "Maximum task count for the gateway ECS service"
  type        = number
  default     = 6

  validation {
    condition     = var.ai_gateway_max_capacity >= var.ai_gateway_min_capacity
    error_message = "ai_gateway_max_capacity must be greater than or equal to ai_gateway_min_capacity."
  }
}

variable "ai_gateway_target_cpu_utilization" {
  description = "Target average CPU utilization percentage for gateway ECS autoscaling"
  type        = number
  default     = 70

  validation {
    condition     = var.ai_gateway_target_cpu_utilization > 0 && var.ai_gateway_target_cpu_utilization <= 100
    error_message = "ai_gateway_target_cpu_utilization must be between 1 and 100."
  }
}

variable "ai_gateway_target_memory_utilization" {
  description = "Target average memory utilization percentage for gateway ECS autoscaling"
  type        = number
  default     = 65

  validation {
    condition     = var.ai_gateway_target_memory_utilization > 0 && var.ai_gateway_target_memory_utilization <= 100
    error_message = "ai_gateway_target_memory_utilization must be between 1 and 100."
  }
}

variable "ai_gateway_log_retention_days" {
  description = "CloudWatch log retention period (days) for gateway ECS logs"
  type        = number
  default     = 14

  validation {
    condition = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1827, 3653
    ], var.ai_gateway_log_retention_days)
    error_message = "ai_gateway_log_retention_days must be a valid CloudWatch Logs retention value."
  }
}

variable "ai_gateway_alb_client_keep_alive" {
  description = "Client keep-alive duration in seconds for the gateway ALB."
  type        = number
  default     = 4000

  validation {
    condition     = var.ai_gateway_alb_client_keep_alive >= 60 && var.ai_gateway_alb_client_keep_alive <= 604800
    error_message = "ai_gateway_alb_client_keep_alive must be between 60 and 604800 seconds."
  }
}

variable "ai_gateway_alb_idle_timeout" {
  description = "Idle timeout in seconds for the gateway ALB."
  type        = number
  default     = 3600

  validation {
    condition     = var.ai_gateway_alb_idle_timeout >= 1 && var.ai_gateway_alb_idle_timeout <= 4000
    error_message = "ai_gateway_alb_idle_timeout must be between 1 and 4000 seconds."
  }
}

variable "ai_gateway_alb_deregistration_delay" {
  description = "Seconds for the gateway target group to wait before deregistering draining targets."
  type        = number
  default     = 600

  validation {
    condition     = var.ai_gateway_alb_deregistration_delay >= 0 && var.ai_gateway_alb_deregistration_delay <= 3600
    error_message = "ai_gateway_alb_deregistration_delay must be between 0 and 3600 seconds."
  }
}

variable "ai_gateway_alb_drop_invalid_header_fields" {
  description = "Whether the AI gateway ALB removes HTTP headers with invalid header names before routing requests."
  type        = bool
  default     = false
}

variable "ai_gateway_usage_signing_key" {
  description = "Optional KMS signing key for Gateway usage credentials. The receiving API must trust its public key; null keeps organization-scoped private ingestion."
  type = object({
    arn = string
  })
  default = null
}

variable "ai_gateway_extra_env_vars" {
  description = "Extra non-secret environment variables for the gateway ECS container. Do not put secret values here. Use ai_gateway_extra_secrets with Secrets Manager ARNs."
  type        = map(string)
  default     = {}

  validation {
    condition = length(setintersection(keys(var.ai_gateway_extra_env_vars), toset([
      "BRAINSTORE_LICENSE_KEY",
      "NATIVE_INFERENCE_SECRET_KEY",
      "LAUNCHDARKLY_SDK_KEY",
      "DD_API_KEY",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
      "PG_URL",
      "REDIS_URL",
      "CRON_OVERRIDE_SECRET_KEY",
    ]))) == 0
    error_message = "Do not set secret-shaped keys in ai_gateway_extra_env_vars. Use ai_gateway_extra_secrets for consumer secrets, or brainstore_license_key / existing_brainstore_license_key_secret for the license."
  }
}

variable "ai_gateway_extra_secrets" {
  description = "Extra ECS secrets for the gateway container. Each entry is a name plus a Secrets Manager valueFrom ARN, optionally pinned as ARN:::version-id. The secret must use the deployment KMS key or the default Secrets Manager key."
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default = []

  validation {
    condition = alltrue([
      for s in var.ai_gateway_extra_secrets : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom))
    ])
    error_message = "ai_gateway_extra_secrets valueFrom must be a Secrets Manager secret ARN, optionally with :json-key:stage:version-id."
  }

  validation {
    condition = length(setintersection(toset([for s in var.ai_gateway_extra_secrets : s.name]), toset([
      "BRAINSTORE_LICENSE_KEY",
      "DD_API_KEY",
      "BRAINTRUST_CUSTOM_CA_BUNDLE",
      "COMPLETIONS_CACHE_REDIS_URL",
      "AUTH_CACHE_REDIS_URL",
    ]))) == 0
    error_message = "Do not reuse a module-owned secret name in ai_gateway_extra_secrets."
  }
}

variable "ai_gateway_cpu_architecture" {
  description = "CPU architecture for the gateway ECS task definition."
  type        = string
  default     = "ARM64"

  validation {
    condition     = contains(["ARM64", "X86_64"], var.ai_gateway_cpu_architecture)
    error_message = "ai_gateway_cpu_architecture must be either ARM64 or X86_64."
  }
}

variable "ai_gateway_authorized_security_groups" {
  description = "Map of security group names to their IDs that are authorized to access the internal gateway ALB. Format: { name = <security_group_id> }"
  type        = map(string)
  default     = {}
}

variable "ai_gateway_enable_execute_command" {
  description = "Enable ECS Exec for gateway tasks."
  type        = bool
  default     = false
}

variable "ai_gateway_braintrust_app_url" {
  description = "Braintrust app URL used by the gateway service."
  type        = string
  default     = "https://www.braintrust.dev"
}

variable "url_security_dns_servers" {
  description = "Comma-separated DNS resolver IP addresses Braintrust backends should query when checking user-supplied URLs. Set this to force URL-security validation through trusted resolvers, such as VPC or corporate DNS, before falling back to the host resolver. Leave empty to use the application default resolver behavior."
  type        = string
  default     = ""
}

variable "url_security_allow_cidrs" {
  description = "Optional comma-separated CIDR ranges that Braintrust backend URL-security validation may allow even if private or reserved. Hard-blocked metadata, link-local, multicast, unspecified, and future-use ranges remain blocked."
  type        = string
  default     = ""
}

variable "enable_brainstore_dedicated_compute" {
  type        = bool
  description = "Support for Brainstore dedicated compute pools. Do not set this unless instructed by support. Not supported with external EKS or create_iam = false. Terraform doesn't track the pools the API creates, so delete every pool before setting this back to false or destroying the deployment. Otherwise the apply fails, because AWS won't delete the pools cluster or its capacity providers while pool services remain."
  default     = false

  validation {
    condition     = !var.enable_brainstore_dedicated_compute || !var.use_deployment_mode_external_eks
    error_message = "enable_brainstore_dedicated_compute is not supported with use_deployment_mode_external_eks = true."
  }

  validation {
    condition     = !var.enable_brainstore_dedicated_compute || var.override_brainstore_iam_role_trust_policy == null
    error_message = "enable_brainstore_dedicated_compute is not supported with override_brainstore_iam_role_trust_policy: the pool reader ECS tasks must be able to assume the Brainstore role."
  }
}

variable "brainstore_benchmark_runner_image" {
  type        = string
  default     = null
  description = "Internal only. Digest-pinned ARM64 benchmark runner image in ECR, readable by the dedicated pool task execution role."

  validation {
    condition     = var.brainstore_benchmark_runner_image == null || (local.enable_brainstore_dedicated_compute && can(regex("^[^[:space:]@]+@sha256:[0-9a-f]{64}$", var.brainstore_benchmark_runner_image)))
    error_message = "brainstore_benchmark_runner_image requires dedicated compute with an ECS API and an image pinned by sha256 digest."
  }
}

variable "brainstore_dedicated_compute_max_instances_per_size" {
  type        = number
  description = "Support for Brainstore dedicated compute pools. Do not set this unless instructed by support. Maximum hosts in each pool size ASG."
  default     = 8

  validation {
    condition     = var.brainstore_dedicated_compute_max_instances_per_size >= 1
    error_message = "brainstore_dedicated_compute_max_instances_per_size must be at least 1."
  }
}

variable "brainstore_dedicated_compute_alb_count" {
  type        = number
  description = "Support for Brainstore dedicated compute pools. Do not set this unless instructed by support. Number of internal pool ALBs, each holding about 99 pools. Lowering it deletes the highest-numbered ALBs and the pool routes on them."
  default     = 1

  validation {
    condition     = var.brainstore_dedicated_compute_alb_count >= 1 && var.brainstore_dedicated_compute_alb_count <= 99 && floor(var.brainstore_dedicated_compute_alb_count) == var.brainstore_dedicated_compute_alb_count
    error_message = "brainstore_dedicated_compute_alb_count must be a whole number from 1 to 99."
  }
}

variable "enable_loop_runtime" {
  type        = bool
  description = "Deploy the dedicated Loop runtime ECS/Fargate service and its MicroVM sandbox. Requires the ECS API data plane and Brainstore."
  default     = false

  validation {
    condition     = !var.enable_loop_runtime || !var.use_deployment_mode_external_eks
    error_message = "enable_loop_runtime is not supported with use_deployment_mode_external_eks = true. The Loop runtime requires the in-VPC ECS API data plane."
  }
}

variable "create_loop_runtime_sandbox_ca_key" {
  type        = bool
  default     = false
  nullable    = false
  description = "Create a dedicated KMS wrapping key for Loop sandbox CAs. The key is managed independently of enable_loop_runtime and has prevent_destroy, so changing this back to false fails the plan. Keep it managed while checkpoints encrypted with it can be restored. See the Loop runtime section of the README to stop managing the key."

  validation {
    condition     = !(var.create_loop_runtime_sandbox_ca_key && var.existing_loop_runtime_sandbox_ca_kms_key != null)
    error_message = "Set either create_loop_runtime_sandbox_ca_key or existing_loop_runtime_sandbox_ca_kms_key, not both."
  }
}

variable "existing_loop_runtime_sandbox_ca_kms_key" {
  description = "Existing caller-owned symmetric KMS key that wraps Loop sandbox CAs. Use it instead of create_loop_runtime_sandbox_ca_key. The module does not change or delete this key. The Loop task role may use it only with the braintrust-sandbox-ca encryption context."
  type = object({
    arn = string
  })
  default = null

  validation {
    condition     = var.existing_loop_runtime_sandbox_ca_kms_key == null ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[a-zA-Z0-9-]+$", var.existing_loop_runtime_sandbox_ca_kms_key.arn))
    error_message = "existing_loop_runtime_sandbox_ca_kms_key.arn must be the full ARN of a dedicated symmetric KMS key."
  }
}

variable "enable_sandbox_service" {
  type        = bool
  default     = true
  description = "Run Loop Runtime's sandboxes on Sandbox Service (Firecracker). Requires create_sandbox_service. No effect while Loop Runtime is disabled. Existing deployments on Lambda MicroVMs set it to false until they migrate; see MIGRATION_V8.md. Lambda files and processes are not migrated."
  validation {
    condition     = !var.enable_sandbox_service || var.create_sandbox_service || !var.enable_loop_runtime
    error_message = "enable_sandbox_service requires create_sandbox_service."
  }
}

variable "create_sandbox_service" {
  type        = bool
  default     = true
  description = "Deploy the Sandbox Service fleet (EKS cluster, workers and installers) for Loop Runtime. No effect while Loop Runtime is disabled. Loop uses it only when enable_sandbox_service is true."
}

variable "create_loop_runtime_microvm" {
  type        = bool
  default     = false
  nullable    = false
  description = "Create the Lambda MicroVM sandbox infrastructure for Loop Runtime. Existing deployments on Lambda MicroVMs set it to true until they migrate; set it back to false after Loop uses Sandbox Service and running MicroVMs have expired. See MIGRATION_V8.md."
  validation {
    condition     = var.create_loop_runtime_microvm || var.enable_sandbox_service || !var.enable_loop_runtime
    error_message = "create_loop_runtime_microvm = false requires enable_sandbox_service, because Loop Runtime needs a sandbox backend."
  }
}

variable "sandbox_worker_instance_types" {
  type        = list(string)
  default     = ["c8id.2xlarge", "c8id.4xlarge", "c8id.8xlarge", "c8id.12xlarge", "c8id.16xlarge"]
  description = "Sandbox worker instance types with local NVMe and nested virtualization (c8id, m8id or r8id), in EKS launch priority order. Availability depends on region and AZ; for example, eu-west-1 offers m8id and r8id but not c8id."
}

variable "sandbox_checkpoint_retention_days" {
  type        = number
  default     = 14
  description = "Days before Sandbox Service checkpoint objects expire. Shared base-image chunks are retained; expired checkpoints start a fresh sandbox. Applies only to a bucket this module creates."
}

variable "create_sandbox_filesystems_bucket" {
  type        = bool
  default     = null
  description = "Set false when supplying a checkpoint bucket ARN that is unknown until apply. By default, Sandbox Service creates a bucket only when no existing ARN is supplied. Never switch a module-managed bucket to caller ownership with this input."

  validation {
    condition     = var.create_sandbox_filesystems_bucket == null ? true : var.create_sandbox_filesystems_bucket == (var.existing_sandbox_filesystems_bucket_arn == null)
    error_message = "Set create_sandbox_filesystems_bucket to false with an existing bucket ARN, or true without one."
  }
}

variable "existing_sandbox_filesystems_bucket_arn" {
  type        = string
  description = "ARN of a Sandbox Service checkpoint bucket this module has never managed. Unused while Loop Runtime or Sandbox Service creation is disabled. The module then creates no checkpoint bucket and does not manage that bucket's encryption, ownership, policy, or lifecycle. Workers and the installer keep the URI s3://<bucket>/sandbox-filesystems; that URI is the checkpoint store identity. Setting this on a stack that already applied a module-created checkpoint bucket destroys that bucket. S3 refuses to delete a nonempty bucket, so the apply fails after the bucket's managed configuration is already gone."
  default     = null

  validation {
    condition     = var.existing_sandbox_filesystems_bucket_arn == null ? true : can(regex("^arn:aws[a-zA-Z-]*:s3:::[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.existing_sandbox_filesystems_bucket_arn))
    error_message = "existing_sandbox_filesystems_bucket_arn must be a valid S3 bucket ARN of the form arn:aws:s3:::<bucket-name>."
  }
}

variable "existing_sandbox_filesystems_bucket_kms_key_arn" {
  type        = string
  description = "Optional ARN of the KMS key that encrypts the existing checkpoint bucket. When set, the Sandbox Service worker role is granted kms:Decrypt and kms:GenerateDataKey on this key, scoped to the bucket. Leave null when the bucket uses SSE-S3 (AES256); the worker role then gets no KMS permissions for it. Only valid together with existing_sandbox_filesystems_bucket_arn."
  default     = null

  validation {
    condition     = var.existing_sandbox_filesystems_bucket_kms_key_arn == null || can(regex("^arn:aws[a-zA-Z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-zA-Z-]+$", var.existing_sandbox_filesystems_bucket_kms_key_arn))
    error_message = "existing_sandbox_filesystems_bucket_kms_key_arn must be a complete KMS key ARN of the form arn:aws:kms:<region>:<account-id>:key/<key-id>. An empty string is not allowed."
  }

  validation {
    condition     = var.existing_sandbox_filesystems_bucket_kms_key_arn == null || var.existing_sandbox_filesystems_bucket_arn != null
    error_message = "existing_sandbox_filesystems_bucket_kms_key_arn requires existing_sandbox_filesystems_bucket_arn to be set."
  }
}

variable "sandbox_service_operator_role_arn" {
  type        = string
  default     = null
  description = "Optional trusted IAM role for administering the private sandbox EKS cluster."
}

variable "sandbox_service_authorized_security_groups" {
  type        = map(string)
  default     = {}
  description = "Additional named security groups allowed to reach sandbox workers on TCP 9400 and the private Kubernetes API on TCP 443."
}

variable "sandbox_service_manage_existing_subnet_network_acl" {
  type        = bool
  default     = true
  nullable    = false
  description = "Manage the dedicated Sandbox Service network ACL and all three subnet associations in a supplied main VPC. Requires the VPC default ACL at first attachment. Set false when another stack owns the ACLs. Module-created VPCs always use the sandbox ACL."
}

variable "sandbox_service_existing_private_subnet_1_id" {
  type        = string
  default     = null
  description = "Dedicated sandbox private subnet 1 in an existing main VPC. Required with an existing VPC (create_vpc = false) when Loop Runtime and create_sandbox_service are enabled. The caller owns routes. See sandbox_service_manage_existing_subnet_network_acl for ACL ownership."
  validation {
    condition     = !(var.create_sandbox_service && var.enable_loop_runtime) || var.create_vpc || try(trimspace(var.sandbox_service_existing_private_subnet_1_id) != "", false)
    error_message = "An existing VPC requires three nonempty dedicated Sandbox Service subnet IDs."
  }
  validation {
    condition     = var.sandbox_service_existing_private_subnet_1_id == null || (!var.create_vpc && try(trimspace(var.sandbox_service_existing_private_subnet_1_id) != "", false))
    error_message = "Sandbox Service existing subnet IDs must be nonempty and are only used with create_vpc = false."
  }
}

variable "sandbox_service_existing_private_subnet_2_id" {
  type        = string
  default     = null
  description = "Dedicated sandbox private subnet 2 in an existing main VPC. Required with an existing VPC (create_vpc = false) when Loop Runtime and create_sandbox_service are enabled. The caller owns routes. See sandbox_service_manage_existing_subnet_network_acl for ACL ownership."
  validation {
    condition     = !(var.create_sandbox_service && var.enable_loop_runtime) || var.create_vpc || try(trimspace(var.sandbox_service_existing_private_subnet_2_id) != "", false)
    error_message = "An existing VPC requires three nonempty dedicated Sandbox Service subnet IDs."
  }
  validation {
    condition     = var.sandbox_service_existing_private_subnet_2_id == null || (!var.create_vpc && try(trimspace(var.sandbox_service_existing_private_subnet_2_id) != "", false))
    error_message = "Sandbox Service existing subnet IDs must be nonempty and are only used with create_vpc = false."
  }
}

variable "sandbox_service_existing_private_subnet_3_id" {
  type        = string
  default     = null
  description = "Dedicated sandbox private subnet 3 in an existing main VPC. Required with an existing VPC (create_vpc = false) when Loop Runtime and create_sandbox_service are enabled. The caller owns routes. See sandbox_service_manage_existing_subnet_network_acl for ACL ownership."
  validation {
    condition     = !(var.create_sandbox_service && var.enable_loop_runtime) || var.create_vpc || try(trimspace(var.sandbox_service_existing_private_subnet_3_id) != "", false)
    error_message = "An existing VPC requires three nonempty dedicated Sandbox Service subnet IDs."
  }
  validation {
    condition     = var.sandbox_service_existing_private_subnet_3_id == null || (!var.create_vpc && try(trimspace(var.sandbox_service_existing_private_subnet_3_id) != "", false))
    error_message = "Sandbox Service existing subnet IDs must be nonempty and are only used with create_vpc = false."
  }
}

variable "loop_runtime_version_override" {
  type        = string
  description = "Override the release tag for Loop Runtime and the Lambda MicroVM guest. Sandbox Service artifacts are pinned in modules/sandbox-service/VERSIONS.json and do not follow this override. Restricted sandbox egress requires Loop runtime 2.16.0 or later. Null uses the module's default version."
  default     = null
}

variable "loop_runtime_task_cpu" {
  type        = number
  description = "CPU units for the Loop runtime ECS task."
  default     = 2048
}

variable "loop_runtime_task_memory" {
  type        = number
  description = "Memory in MiB for the Loop runtime ECS task."
  default     = 8192
}

variable "loop_runtime_ephemeral_storage_gib" {
  type        = number
  description = "Task ephemeral storage in GiB for the Loop runtime. Set 21 through 200. Null uses the Fargate default of 20."
  default     = null
}

variable "loop_runtime_min_capacity" {
  type        = number
  description = "Minimum number of Loop runtime ECS tasks."
  default     = 1
}

variable "loop_runtime_max_capacity" {
  type        = number
  description = "Maximum number of Loop runtime ECS tasks."
  default     = 50
}

variable "loop_runtime_target_cpu_utilization" {
  type        = number
  description = "Target average CPU use percentage for Loop runtime autoscaling."
  default     = 40
}

variable "loop_runtime_target_memory_utilization" {
  type        = number
  description = "Target average memory use percentage for Loop runtime autoscaling."
  default     = 50
}

variable "loop_runtime_target_conversation_utilization" {
  type        = number
  description = "Target average claimed conversation use percentage for Loop runtime autoscaling."
  default     = 50
}

variable "loop_runtime_log_retention_days" {
  type        = number
  description = "CloudWatch log retention days for Loop runtime container logs."
  default     = 14

  validation {
    condition = contains([
      1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180,
      365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653
    ], var.loop_runtime_log_retention_days)
    error_message = "loop_runtime_log_retention_days must be a valid CloudWatch Logs retention value."
  }
}

variable "loop_runtime_enable_execute_command" {
  type        = bool
  description = "Enable ECS Exec on the Loop runtime service."
  default     = false
}

variable "loop_runtime_alb_deregistration_delay" {
  type        = number
  description = "Deregistration delay in seconds for the Loop runtime ALB target group."
  default     = 900
}

variable "loop_runtime_extra_env_vars" {
  type        = map(string)
  description = "Extra environment variables for the Loop runtime container."
  default     = {}
  nullable    = false

  validation {
    condition     = !contains(keys(var.loop_runtime_extra_env_vars), "LOOP_SANDBOX_CA_KMS_KEY")
    error_message = "Set the sandbox CA key with create_loop_runtime_sandbox_ca_key or existing_loop_runtime_sandbox_ca_kms_key, not LOOP_SANDBOX_CA_KMS_KEY, so the Loop task role is granted use of the key."
  }
}

variable "loop_runtime_extra_secrets" {
  description = "Extra ECS secrets for the Loop runtime container. Each entry is a name plus a Secrets Manager valueFrom ARN, optionally with :json-key:stage:version-id. The Loop task execution role gets GetSecretValue on each secret ARN. The secret must use the deployment KMS key or the default Secrets Manager key."
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default = []

  validation {
    condition = alltrue([
      for s in var.loop_runtime_extra_secrets : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom))
    ])
    error_message = "loop_runtime_extra_secrets valueFrom must be a Secrets Manager secret ARN, optionally with :json-key:stage:version-id."
  }

  validation {
    condition = length(setintersection(toset([for s in var.loop_runtime_extra_secrets : s.name]), toset([
      "BRAINSTORE_LICENSE_KEY",
      "BRAINSTORE_METADATA_URI",
      "BRAINSTORE_WAL_URI",
      "BRAINSTORE_XACT_MANAGER_URI",
      "BRAINSTORE_REDIS_URI",
      "BRAINSTORE_LOCKS_URI",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
    ]))) == 0
    error_message = "Do not reuse a module-owned secret name in loop_runtime_extra_secrets."
  }
}

variable "loop_runtime_microvm_minimum_memory_mib" {
  type        = number
  description = "Minimum memory in MiB for sandbox MicroVMs."
  default     = 2048
}

variable "loop_runtime_microvm_max_idle_duration_seconds" {
  type        = number
  description = "Idle seconds before a sandbox MicroVM suspends."
  default     = 900
}

variable "loop_runtime_microvm_suspended_duration_seconds" {
  type        = number
  description = "Seconds that a suspended sandbox MicroVM remains available before termination."
  default     = 28800
}

variable "loop_runtime_microvm_maximum_duration_seconds" {
  type        = number
  description = "Maximum sandbox MicroVM lifetime in active or suspended states."
  default     = 28800
}

variable "loop_runtime_microvm_auth_token_expiration_minutes" {
  type        = number
  description = "Endpoint authentication token lifetime in minutes for sandbox MicroVM requests."
  default     = 30
}

variable "enable_loop_runtime_microvm_runtime_logs" {
  type        = bool
  description = "Export Loop runtime MicroVM output to CloudWatch. Sandbox output can contain sensitive data."
  default     = false
}

# tflint-ignore: terraform_unused_declarations
variable "loop_runtime_sandbox_egress_mode" {
  type        = string
  description = "Deprecated. Loop runtime sandboxes always use restricted egress; the only accepted value is restricted."
  default     = "restricted"

  validation {
    condition     = var.loop_runtime_sandbox_egress_mode == "restricted"
    error_message = "loop_runtime_sandbox_egress_mode only supports \"restricted\"; internet egress was removed."
  }
}

variable "loop_runtime_sandbox_vpc_cidr" {
  type        = string
  description = "IPv4 CIDR block for the module-managed Loop sandbox VPC. Ignored when loop_runtime_sandbox_existing_vpc_id is set. Changing this after deployment replaces the sandbox VPC and subnets."
  default     = "10.255.0.0/16"
  nullable    = false

  validation {
    condition = can(cidrnetmask(var.loop_runtime_sandbox_vpc_cidr)) && try(
      tonumber(split("/", var.loop_runtime_sandbox_vpc_cidr)[1]) >= 16 &&
      tonumber(split("/", var.loop_runtime_sandbox_vpc_cidr)[1]) <= 21,
      false,
    )
    error_message = "loop_runtime_sandbox_vpc_cidr must be a valid IPv4 CIDR with a prefix length from /16 through /21 to accommodate six /24 subnets."
  }
}

variable "loop_runtime_sandbox_existing_vpc_id" {
  type        = string
  description = "Optional dedicated VPC for restricted sandbox egress. The caller controls routes and, unless loop_runtime_sandbox_manage_existing_vpc_dns_firewall is true, DNS restrictions."
  default     = null

  validation {
    condition     = var.loop_runtime_sandbox_existing_vpc_id == null ? true : trimspace(var.loop_runtime_sandbox_existing_vpc_id) != ""
    error_message = "loop_runtime_sandbox_existing_vpc_id must be null or a nonempty VPC ID."
  }
}

variable "loop_runtime_sandbox_manage_existing_vpc_dns_firewall" {
  type        = bool
  description = "Manage DNS Firewall in the supplied dedicated sandbox VPC, allowing only the egress gateway endpoint hostname. False leaves DNS policy to the caller. DNS Firewall is always managed in the module-created sandbox VPC."
  default     = false
}

variable "loop_runtime_sandbox_existing_private_subnet_1_id" {
  type        = string
  description = "ID of existing private subnet 1 in the Loop runtime sandbox VPC. Required with loop_runtime_sandbox_existing_vpc_id."
  default     = null

  validation {
    condition     = (var.loop_runtime_sandbox_existing_vpc_id == null) == (var.loop_runtime_sandbox_existing_private_subnet_1_id == null)
    error_message = "loop_runtime_sandbox_existing_vpc_id and loop_runtime_sandbox_existing_private_subnet_1_id must be supplied together."
  }

  validation {
    condition     = var.loop_runtime_sandbox_existing_private_subnet_1_id == null ? true : trimspace(var.loop_runtime_sandbox_existing_private_subnet_1_id) != ""
    error_message = "loop_runtime_sandbox_existing_private_subnet_1_id must be null or a nonempty subnet ID."
  }
}

variable "loop_runtime_sandbox_existing_private_subnet_2_id" {
  type        = string
  description = "ID of existing private subnet 2 in the Loop runtime sandbox VPC. Required with loop_runtime_sandbox_existing_vpc_id."
  default     = null

  validation {
    condition     = (var.loop_runtime_sandbox_existing_vpc_id == null) == (var.loop_runtime_sandbox_existing_private_subnet_2_id == null)
    error_message = "loop_runtime_sandbox_existing_vpc_id and loop_runtime_sandbox_existing_private_subnet_2_id must be supplied together."
  }

  validation {
    condition     = var.loop_runtime_sandbox_existing_private_subnet_2_id == null ? true : trimspace(var.loop_runtime_sandbox_existing_private_subnet_2_id) != ""
    error_message = "loop_runtime_sandbox_existing_private_subnet_2_id must be null or a nonempty subnet ID."
  }
}

variable "loop_runtime_sandbox_existing_private_subnet_3_id" {
  type        = string
  description = "ID of existing private subnet 3 in the Loop runtime sandbox VPC. Required with loop_runtime_sandbox_existing_vpc_id."
  default     = null

  validation {
    condition     = (var.loop_runtime_sandbox_existing_vpc_id == null) == (var.loop_runtime_sandbox_existing_private_subnet_3_id == null)
    error_message = "loop_runtime_sandbox_existing_vpc_id and loop_runtime_sandbox_existing_private_subnet_3_id must be supplied together."
  }

  validation {
    condition     = var.loop_runtime_sandbox_existing_private_subnet_3_id == null ? true : trimspace(var.loop_runtime_sandbox_existing_private_subnet_3_id) != ""
    error_message = "loop_runtime_sandbox_existing_private_subnet_3_id must be null or a nonempty subnet ID."
  }

  validation {
    condition = var.loop_runtime_sandbox_existing_vpc_id == null || length(distinct([
      var.loop_runtime_sandbox_existing_private_subnet_1_id,
      var.loop_runtime_sandbox_existing_private_subnet_2_id,
      var.loop_runtime_sandbox_existing_private_subnet_3_id,
    ])) == 3
    error_message = "The Loop runtime sandbox private subnet IDs must be distinct."
  }
}

variable "braintrust_api_version_override" {
  type        = string
  description = "Optional API ECS image tag override. If unset, uses modules/api-ecs/VERSIONS.json."
  default     = null

  validation {
    condition     = var.braintrust_api_version_override == null || var.braintrust_api_version_override != ""
    error_message = "braintrust_api_version_override must be null or a non-empty string."
  }
}

variable "enable_private_dataplane" {
  type        = bool
  description = "Private mode serves the data plane through the internal API ALB without CloudFront. It requires ECS, the private AI gateway, and a customer hostname and certificate. It supports module-managed or customer-supplied main and quarantine VPCs. A change to this setting causes an outage."
  default     = false

  validation {
    condition     = !var.enable_private_dataplane || !var.use_deployment_mode_external_eks
    error_message = "Private mode does not support external EKS."
  }
}

variable "enable_voice_sessions" {
  type        = bool
  description = "Enable hosted voice session creation and WebSocket connections on the background API ECS pool. Defaults to enabled, except with external EKS, which does not support it, or when braintrust_api_version_override is set. Requires API version 2.24.0 or later."
  default     = null

  validation {
    condition     = var.enable_voice_sessions != true || !var.use_deployment_mode_external_eks
    error_message = "This module does not configure hosted voice for external EKS."
  }

  # Older images lack the voice routes and the VoiceSlotUtilizationPercent metric.
  # A scale-in-enabled target tracking policy without data blocks background scale-in.
  # Tags that are not vX.Y versions, such as commit SHAs, are not checked.
  validation {
    condition = var.enable_voice_sessions != true || try(
      tonumber(regex("^v?([0-9]+)\\.([0-9]+)\\.", var.braintrust_api_version_override)[0]) * 1000
      + tonumber(regex("^v?([0-9]+)\\.([0-9]+)\\.", var.braintrust_api_version_override)[1]) >= 2024,
      true
    )
    error_message = "Hosted voice requires API v2.24.0 or later. Upgrade braintrust_api_version_override or set enable_voice_sessions = false."
  }
}

variable "braintrust_api_log_retention_days" {
  description = "CloudWatch log retention period (days) for API ECS logs."
  type        = number
  default     = 14

  validation {
    condition = contains([
      1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180,
      365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653
    ], var.braintrust_api_log_retention_days)
    error_message = "braintrust_api_log_retention_days must be a valid CloudWatch Logs retention value."
  }
}

variable "braintrust_api_cpu" {
  description = "CPU units for the braintrust-api ECS task definition (user-interactive queries)."
  type        = number
  default     = 1024
}

variable "braintrust_api_memory" {
  description = "Memory in MiB for the braintrust-api ECS task definition."
  type        = number
  default     = 8192
}

variable "braintrust_api_min_count" {
  description = "Minimum number of braintrust-api ECS tasks. Desired count is managed by Application Auto Scaling."
  type        = number
  default     = 3

  validation {
    condition     = var.braintrust_api_min_count >= 1
    error_message = "braintrust_api_min_count must be at least 1."
  }
}

variable "braintrust_api_max_count" {
  description = "Maximum number of braintrust-api ECS tasks."
  type        = number
  default     = 50

  validation {
    condition     = var.braintrust_api_max_count >= var.braintrust_api_min_count
    error_message = "braintrust_api_max_count must be greater than or equal to braintrust_api_min_count."
  }
}

variable "braintrust_api_deployment_maximum_percent" {
  description = "Upper limit, as a percentage of desired count, on running braintrust-api ECS tasks during a rolling deployment. Lower values reduce the extra Fargate capacity a deployment launches but slow the rollout. Must be between 101 and 200, and must allow at least one extra task at the minimum task count."
  type        = number
  default     = 200

  validation {
    condition     = var.braintrust_api_deployment_maximum_percent > 100 && var.braintrust_api_deployment_maximum_percent <= 200
    error_message = "braintrust_api_deployment_maximum_percent must be greater than 100 and at most 200."
  }

  validation {
    condition     = floor(var.braintrust_api_min_count * var.braintrust_api_deployment_maximum_percent / 100) > var.braintrust_api_min_count
    error_message = "braintrust_api_deployment_maximum_percent must allow at least one extra braintrust-api task during a deployment at braintrust_api_min_count. Raise the percentage or the minimum count."
  }
}

variable "braintrust_api_cpu_autoscaling" {
  description = "CPU target tracking autoscaling for the braintrust-api ECS service."
  type = object({
    target_value       = optional(number, 50)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_memory_autoscaling" {
  description = "Memory target tracking autoscaling for the braintrust-api ECS service."
  type = object({
    target_value       = optional(number, 75)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_event_loop_utilization_autoscaling" {
  description = "EventLoopUtilizationPercent target tracking autoscaling for the braintrust-api ECS service."
  type = object({
    target_value       = optional(number, 40)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_event_loop_delay_autoscaling" {
  description = "EventLoopDelayMeanMs step scaling autoscaling for the braintrust-api ECS service."
  type = object({
    evaluation_periods = optional(number, 2)
    period             = optional(number, 60)
    cooldown           = optional(number, 60)
    steps = optional(list(object({
      threshold_ms       = number
      scaling_adjustment = number
      })), [
      { threshold_ms = 50, scaling_adjustment = 10 },
      { threshold_ms = 70, scaling_adjustment = 25 },
      { threshold_ms = 150, scaling_adjustment = 50 },
    ])
  })

  default = {}
}

variable "braintrust_api_ingest_cpu" {
  description = "CPU units for the braintrust-api-ingest ECS task definition."
  type        = number
  default     = 1024
}

variable "braintrust_api_ingest_memory" {
  description = "Memory in MiB for the braintrust-api-ingest ECS task definition."
  type        = number
  default     = 8192
}

variable "braintrust_api_ingest_min_count" {
  description = "Minimum number of braintrust-api-ingest ECS tasks. Desired count is managed by Application Auto Scaling."
  type        = number
  default     = 6

  validation {
    condition     = var.braintrust_api_ingest_min_count >= 1
    error_message = "braintrust_api_ingest_min_count must be at least 1."
  }
}

variable "braintrust_api_ingest_max_count" {
  description = "Maximum number of braintrust-api-ingest ECS tasks."
  type        = number
  default     = 200

  validation {
    condition     = var.braintrust_api_ingest_max_count >= var.braintrust_api_ingest_min_count
    error_message = "braintrust_api_ingest_max_count must be greater than or equal to braintrust_api_ingest_min_count."
  }
}

variable "braintrust_api_ingest_deployment_maximum_percent" {
  description = "Upper limit, as a percentage of desired count, on running braintrust-api-ingest ECS tasks during a rolling deployment. Lower values reduce the extra Fargate capacity a deployment launches but slow the rollout. Must be between 101 and 200, and must allow at least one extra task at the minimum task count."
  type        = number
  default     = 200

  validation {
    condition     = var.braintrust_api_ingest_deployment_maximum_percent > 100 && var.braintrust_api_ingest_deployment_maximum_percent <= 200
    error_message = "braintrust_api_ingest_deployment_maximum_percent must be greater than 100 and at most 200."
  }

  validation {
    condition     = floor(var.braintrust_api_ingest_min_count * var.braintrust_api_ingest_deployment_maximum_percent / 100) > var.braintrust_api_ingest_min_count
    error_message = "braintrust_api_ingest_deployment_maximum_percent must allow at least one extra braintrust-api-ingest task during a deployment at braintrust_api_ingest_min_count. Raise the percentage or the minimum count."
  }
}

variable "braintrust_api_ingest_cpu_autoscaling" {
  description = "CPU target tracking autoscaling for the braintrust-api-ingest ECS service."
  type = object({
    target_value       = optional(number, 50)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_ingest_memory_autoscaling" {
  description = "Memory target tracking autoscaling for the braintrust-api-ingest ECS service."
  type = object({
    target_value       = optional(number, 75)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_ingest_event_loop_utilization_autoscaling" {
  description = "EventLoopUtilizationPercent target tracking autoscaling for the braintrust-api-ingest ECS service."
  type = object({
    target_value       = optional(number, 40)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_ingest_event_loop_delay_autoscaling" {
  description = "EventLoopDelayMeanMs step scaling autoscaling for the braintrust-api-ingest ECS service."
  type = object({
    evaluation_periods = optional(number, 2)
    period             = optional(number, 60)
    cooldown           = optional(number, 60)
    steps = optional(list(object({
      threshold_ms       = number
      scaling_adjustment = number
      })), [
      { threshold_ms = 100, scaling_adjustment = 15 },
      { threshold_ms = 200, scaling_adjustment = 30 },
      { threshold_ms = 400, scaling_adjustment = 100 },
    ])
  })

  default = {}
}

variable "braintrust_api_background_cpu" {
  description = "CPU units for the braintrust-api-background ECS task definition."
  type        = number
  default     = 1024
}

variable "braintrust_api_background_memory" {
  description = "Memory in MiB for the braintrust-api-background ECS task definition."
  type        = number
  default     = 8192
}

variable "braintrust_api_background_min_count" {
  description = "Minimum number of braintrust-api-background ECS tasks. Desired count is managed by Application Auto Scaling."
  type        = number
  default     = 3

  validation {
    condition     = var.braintrust_api_background_min_count >= 1
    error_message = "braintrust_api_background_min_count must be at least 1."
  }
}

variable "braintrust_api_background_max_count" {
  description = "Maximum number of braintrust-api-background ECS tasks."
  type        = number
  default     = 50

  validation {
    condition     = var.braintrust_api_background_max_count >= var.braintrust_api_background_min_count
    error_message = "braintrust_api_background_max_count must be greater than or equal to braintrust_api_background_min_count."
  }
}

variable "braintrust_api_background_deployment_maximum_percent" {
  description = "Upper limit, as a percentage of desired count, on running braintrust-api-background ECS tasks during a rolling deployment. Lower values reduce the extra Fargate capacity a deployment launches but slow the rollout. Must be between 101 and 200, and must allow at least one extra task at the minimum task count."
  type        = number
  default     = 200

  validation {
    condition     = var.braintrust_api_background_deployment_maximum_percent > 100 && var.braintrust_api_background_deployment_maximum_percent <= 200
    error_message = "braintrust_api_background_deployment_maximum_percent must be greater than 100 and at most 200."
  }

  validation {
    condition     = floor(var.braintrust_api_background_min_count * var.braintrust_api_background_deployment_maximum_percent / 100) > var.braintrust_api_background_min_count
    error_message = "braintrust_api_background_deployment_maximum_percent must allow at least one extra braintrust-api-background task during a deployment at braintrust_api_background_min_count. Raise the percentage or the minimum count."
  }
}

variable "braintrust_api_background_cpu_autoscaling" {
  description = "CPU target tracking autoscaling for the braintrust-api-background ECS service."
  type = object({
    target_value       = optional(number, 50)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_background_memory_autoscaling" {
  description = "Memory target tracking autoscaling for the braintrust-api-background ECS service."
  type = object({
    target_value       = optional(number, 75)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_background_event_loop_utilization_autoscaling" {
  description = "EventLoopUtilizationPercent target tracking autoscaling for the braintrust-api-background ECS service."
  type = object({
    target_value       = optional(number, 40)
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })

  default = {}
}

variable "braintrust_api_background_event_loop_delay_autoscaling" {
  description = "EventLoopDelayMeanMs step scaling autoscaling for the braintrust-api-background ECS service."
  type = object({
    evaluation_periods = optional(number, 2)
    period             = optional(number, 60)
    cooldown           = optional(number, 60)
    steps = optional(list(object({
      threshold_ms       = number
      scaling_adjustment = number
      })), [
      { threshold_ms = 100, scaling_adjustment = 15 },
      { threshold_ms = 200, scaling_adjustment = 30 },
      { threshold_ms = 400, scaling_adjustment = 100 },
    ])
  })

  default = {}
}

variable "braintrust_api_extra_env_vars" {
  description = "Extra non-secret environment variables shared by foreground, ingest, and background API ECS containers. Use braintrust_api_extra_secrets for Secrets Manager ARNs."
  type        = map(string)
  default     = {}

  validation {
    condition = length(setintersection(keys(var.braintrust_api_extra_env_vars), toset([
      "BRAINSTORE_LICENSE_KEY",
      "NATIVE_INFERENCE_SECRET_KEY",
      "LAUNCHDARKLY_SDK_KEY",
      "DD_API_KEY",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
      "PG_URL",
      "REDIS_URL",
      "CRON_OVERRIDE_SECRET_KEY",
    ]))) == 0
    error_message = "Do not set secret-shaped keys in braintrust_api_extra_env_vars. Use braintrust_api_extra_secrets for consumer secrets, or brainstore_license_key / existing_brainstore_license_key_secret for the license."
  }
}

variable "braintrust_api_extra_secrets" {
  description = "Extra ECS secrets for the API containers. Each entry is a name plus a Secrets Manager valueFrom ARN, optionally pinned as ARN:::version-id. The secret must use the deployment KMS key or the default Secrets Manager key."
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default = []

  validation {
    condition = alltrue([
      for s in var.braintrust_api_extra_secrets : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom))
    ])
    error_message = "braintrust_api_extra_secrets valueFrom must be a Secrets Manager secret ARN, optionally with :json-key:stage:version-id."
  }

  validation {
    condition = length(setintersection(toset([for s in var.braintrust_api_extra_secrets : s.name]), toset([
      "BRAINSTORE_LICENSE_KEY",
      "DD_API_KEY",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
      "PG_URL",
      "REDIS_URL",
      "BRAINTRUST_CUSTOM_CA_BUNDLE",
    ]))) == 0
    error_message = "Do not reuse a module-owned secret name in braintrust_api_extra_secrets."
  }
}

variable "function_secret_keys" {
  description = "Optional Secrets Manager secret containing the JSON keyring for FUNCTION_SECRET_KEY. Defaults to the legacy key; redeploy consumers after secret updates."
  type = object({
    secret_arn = string
  })
  default = null
}

variable "service_token_secret_keys" {
  description = "Optional Secrets Manager secret containing the JSON keyring for SERVICE_TOKEN_SECRET_KEY. Defaults to the legacy key; redeploy consumers after secret updates."
  type = object({
    secret_arn = string
  })
  default = null
}

variable "custom_ca_bundle_secret_arn" {
  description = "Optional ARN of an existing AWS Secrets Manager secret containing a PEM-encoded custom CA bundle for API ECS, Brainstore EC2, and Gateway ECS outbound HTTPS. Create the secret before the plan that sets this. A direct reference to a secret created in the same apply fails the plan with Invalid count argument, and so does a string template that holds nothing but that reference. A template with literal text around the reference, such as the ARN prefix followed by the secret's name, works."
  type        = string
  default     = null
}

variable "custom_ca_bundle_kms_key_arn" {
  description = "Optional ARN of the customer-managed KMS key encrypting custom_ca_bundle_secret_arn. Leave unset when the secret uses the default Secrets Manager KMS key."
  type        = string
  default     = null

  validation {
    condition     = var.custom_ca_bundle_kms_key_arn == null || var.custom_ca_bundle_secret_arn != null
    error_message = "custom_ca_bundle_secret_arn must be set when custom_ca_bundle_kms_key_arn is set."
  }
}

variable "braintrust_api_authorized_security_groups" {
  description = "Map of security group names to their IDs that are authorized to access the internal API ECS ALB. Format: { name = <security_group_id> }"
  type        = map(string)
  default     = {}
}

variable "braintrust_api_authorized_cidr_blocks" {
  description = "CIDR blocks authorized to access the internal API ECS ALB."
  type        = list(string)
  default     = []
}

variable "braintrust_api_alb_certificate_arn" {
  description = "Optional ACM certificate ARN for the internal API ECS ALB. When set together with braintrust_api_alb_custom_domain, the ALB serves HTTPS on port 443 instead of plain HTTP on port 80, plain HTTP is disabled, and customer API URLs use https://<braintrust_api_alb_custom_domain>. Private mode also provides HTTP port 8000 for internal callbacks. Defaults to plain HTTP."
  type        = string
  default     = null
}

variable "braintrust_api_alb_custom_domain" {
  description = "Optional custom domain served by the internal API ECS ALB. Must be covered by braintrust_api_alb_certificate_arn and resolve to the ALB. When set together with braintrust_api_alb_certificate_arn, the ALB serves HTTPS on port 443. Defaults to plain HTTP using the ALB's AWS-assigned DNS name."
  type        = string
  default     = null

  validation {
    condition     = (var.braintrust_api_alb_custom_domain == null) == (var.braintrust_api_alb_certificate_arn == null)
    error_message = "braintrust_api_alb_custom_domain and braintrust_api_alb_certificate_arn must both be set or both be null."
  }
}

variable "braintrust_api_alb_drop_invalid_header_fields" {
  description = "Whether the Braintrust API ALB removes HTTP headers with invalid header names before routing requests."
  type        = bool
  default     = false
}

variable "api_ecs_enable_execute_command" {
  description = "Enable ECS Exec for API ECS tasks."
  type        = bool
  default     = false
}

# tflint-ignore: terraform_unused_declarations
variable "braintrust_api_url" {
  description = "Legacy API URL input for external EKS deployments. Configure the gateway API URL through Helm."
  type        = string
  default     = null
}

variable "disable_billing_telemetry_aggregation" {
  description = "Disable billing telemetry aggregation. Do not disable this unless instructed by support."
  type        = bool
  default     = false
}

variable "enable_scheduled_jobs" {
  type        = bool
  description = "Enable the automation, billing, and catchup schedules. The functions stay deployed either way. Set false to create those schedules disabled, so nothing invokes the functions."
  default     = true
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

variable "whitelisted_origins" {
  description = "List of origins to whitelist for CORS"
  type        = list(string)
  default     = []
}

variable "s3_additional_allowed_origins" {
  description = "Additional CORS origins applied to both the code bundle and lambda responses buckets. Merged with any bucket-specific values from s3_code_bundle_additional_allowed_origins and s3_lambda_responses_additional_allowed_origins. Supports wildcards in the domain name."
  type        = list(string)
  default     = []
}

variable "s3_code_bundle_additional_allowed_origins" {
  description = "Additional CORS origins for the code bundle bucket only. Supports wildcards in the domain name."
  type        = list(string)
  default     = []
}

variable "s3_lambda_responses_additional_allowed_origins" {
  description = "Additional CORS origins for the lambda responses bucket only. Supports wildcards in the domain name."
  type        = list(string)
  default     = []
}

variable "manage_s3_public_access_block" {
  description = "Manage all four S3 Block Public Access settings on module-created buckets (default true). Set false only for new deployments where AWS defaults and customer account/organization controls own these settings. Changing true to false on an existing deployment deletes its managed bucket-level configurations."
  type        = bool
  default     = true
  nullable    = false
}

variable "enable_s3_bucket_abac" {
  description = "Enable attribute-based access control (ABAC) on S3 buckets managed by this module. When enabled, bucket tags can be used in authorization policies and tag management requires s3:TagResource, s3:UntagResource, and s3:ListTagsForResource."
  type        = bool
  default     = false
}

variable "s3_server_access_logging" {
  description = "Opt-in. Configure S3 server access logging for the brainstore, code-bundle, and lambda-responses buckets. Leave null to disable (default). Attach the destination bucket policy that grants s3:PutObject to logging.s3.amazonaws.com before setting this variable. The destination bucket must be in the same AWS account and region as this deployment, must not have Object Lock, and must use SSE-S3 (AES256) default encryption, not SSE-KMS. Useful for audit and compliance requirements."
  type = object({
    bucket = string
    prefix = optional(string)
  })
  default = null

  validation {
    condition = var.s3_server_access_logging == null ? true : (
      length(var.s3_server_access_logging.bucket) > 0 && (
        var.s3_server_access_logging.prefix == null ||
        var.s3_server_access_logging.prefix == "" ||
        endswith(var.s3_server_access_logging.prefix, "/")
      )
    )
    error_message = "s3_server_access_logging.bucket must be non-empty; prefix must be null, empty, or end with '/'."
  }
}

variable "existing_attachment_s3_bucket_arn" {
  description = "Optional ARN of a caller-provided S3 bucket used to store attachments. The module configures the API and Terraform-managed Brainstore to use this bucket, grants API roles access, and allows Brainstore to list and delete attachment objects. By default attachments use the code bundle bucket."
  type        = string
  default     = null

  validation {
    condition     = var.existing_attachment_s3_bucket_arn == null || can(regex("^arn:aws[a-zA-Z-]*:s3:::[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", coalesce(var.existing_attachment_s3_bucket_arn, "arn:aws:s3:::placeholder")))
    error_message = "existing_attachment_s3_bucket_arn must be an S3 bucket ARN of the form arn:aws:s3:::<bucket-name>."
  }
}

variable "existing_attachment_s3_bucket_kms_key_arn" {
  description = "Opt-in. ARN of the KMS key used to encrypt the caller-provided attachment bucket (see existing_attachment_s3_bucket_arn). When set, the API roles are granted KMS permissions on this key. Requires existing_attachment_s3_bucket_arn. Leave null when the bucket uses SSE-S3 (AES256) or no attachment bucket is configured."
  type        = string
  default     = null

  validation {
    condition     = var.existing_attachment_s3_bucket_kms_key_arn == null || can(regex("^arn:aws[a-zA-Z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-zA-Z-]+$", coalesce(var.existing_attachment_s3_bucket_kms_key_arn, "arn:aws:kms:us-east-1:000000000000:key/placeholder")))
    error_message = "existing_attachment_s3_bucket_kms_key_arn must be a complete KMS key ARN of the form arn:aws:kms:<region>:<account-id>:key/<key-id>."
  }

  validation {
    condition     = var.existing_attachment_s3_bucket_kms_key_arn == null || var.existing_attachment_s3_bucket_arn != null
    error_message = "existing_attachment_s3_bucket_arn is required when existing_attachment_s3_bucket_kms_key_arn is set."
  }
}

variable "external_attachment_s3_bucket_arns" {
  description = "Opt-in. ARNs of caller-owned S3 buckets that hold external attachments (`s3://` URLs). Each ARN must name an exact 3-63-character bucket, or use one trailing `*` after a literal 3-62-character prefix to identify ephemeral buckets (for example, `arn:aws:s3:::example-*`). The API role is granted s3:GetObject on their objects, with no list access. The attachment endpoint signs a download for any s3:// URL an authenticated org member supplies. This module does not create, own, or modify the buckets. Same-account buckets are readable through this identity policy, subject to other denies; a bucket in another account must also grant the API role in its bucket policy. Empty disables the feature (default)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for arn in var.external_attachment_s3_bucket_arns : can(regex("^arn:aws[a-zA-Z-]*:s3:::(?:[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]|[a-z0-9][a-z0-9.-]{2,61}\\*)$", arn))])
    error_message = "external_attachment_s3_bucket_arns must contain S3 bucket ARNs with either an exact 3-63-character bucket name or a literal 3-62-character prefix followed by one trailing * for ephemeral buckets."
  }
}

variable "external_attachment_s3_bucket_kms_key_arns" {
  description = "Opt-in. ARNs of the KMS keys that encrypt the external_attachment_s3_bucket_arns buckets. The API role is granted kms:Decrypt on these keys through S3 only. A `key/*` ARN with a concrete region and account grants every key in that region and account; alias ARNs remain rejected. A key in another account must also grant the API role in its key policy."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for arn in var.external_attachment_s3_bucket_kms_key_arns : can(regex("^arn:aws[a-zA-Z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/([0-9a-zA-Z-]+|\\*)$", arn))])
    error_message = "external_attachment_s3_bucket_kms_key_arns must contain KMS key ARNs of the form arn:aws:kms:<region>:<account-id>:key/<key-id>, or arn:aws:kms:<region>:<account-id>:key/* to allow all keys in an account and region."
  }

  validation {
    condition     = length(var.external_attachment_s3_bucket_kms_key_arns) == 0 || length(var.external_attachment_s3_bucket_arns) > 0
    error_message = "external_attachment_s3_bucket_arns is required when external_attachment_s3_bucket_kms_key_arns is set."
  }
}

variable "outbound_rate_limit_max_requests" {
  description = "The maximum number of requests per user allowed in the time frame specified by OutboundRateLimitMaxRequests. Setting to 0 will disable rate limits"
  type        = number
  default     = 0
}

variable "outbound_rate_limit_window_minutes" {
  description = "The time frame in minutes over which rate per-user rate limits are accumulated"
  type        = number
  default     = 1
}

variable "unsafe_url_request_mode" {
  description = "Controls how Braintrust backends handle outbound requests to user-supplied URLs that fail URL-security checks, such as URLs resolving to private or reserved IP ranges. Use off to allow, proxy to proxy, warn to allow with warnings, or reject to block. Leave empty to use the application default of warn."
  type        = string
  default     = ""

  validation {
    condition     = contains(["", "off", "proxy", "warn", "reject"], var.unsafe_url_request_mode == null ? "" : trimspace(var.unsafe_url_request_mode))
    error_message = "unsafe_url_request_mode must be empty or one of: off, proxy, warn, reject."
  }
}

variable "custom_domain" {
  description = "Custom domain name for the CloudFront distribution"
  type        = string
  default     = null
}

variable "quarantine_proxy_url" {
  description = "Optional explicit QUARANTINE_PROXY_URL on API ECS for quarantine UDF LLM calls. Always wins over auto-selection. When null, precedence is the module-created PrivateLink endpoint, then the CloudFront /v1/proxy URL. CloudFront always serves that path from the private gateway. Existing quarantine VPCs can use module-created PrivateLink; public URLs require outbound connectivity. See use_private_gateway_quarantine_proxy."
  type        = string
  default     = null

  validation {
    # Ternary so trimspace is not called when the value is null.
    condition     = var.quarantine_proxy_url == null ? true : trimspace(var.quarantine_proxy_url) != ""
    error_message = "quarantine_proxy_url must be null or a non-empty URL. Whitespace-only values are rejected."
  }
}

variable "create_quarantine_api_access" {
  description = "Private mode can provide quarantine access to the API and AI Gateway through one API ALB endpoint. This input defaults to false. Public mode ignores this input. Private mode requires enable_quarantine_vpc when this input is true. The API release must support QUARANTINE_API_ACCESS_ENABLED and QUARANTINE_API_URL."
  type        = bool
  default     = false

  validation {
    condition     = !var.enable_private_dataplane || !var.create_quarantine_api_access || var.enable_quarantine_vpc
    error_message = "Private quarantine API access requires enable_quarantine_vpc."
  }
}

variable "use_private_gateway_quarantine_proxy" {
  description = "Create quarantine-to-gateway PrivateLink through an internal NLB, the gateway ALB, and an interface endpoint. Supports managed or existing main and quarantine VPCs. Private mode ignores this flag and uses create_quarantine_api_access. Must be false in external EKS mode, where Helm owns the gateway. PrivateLink requires enable_quarantine_vpc. Otherwise, quarantine_proxy_url is required. Both VPCs must use the provider account and region, with private subnets in the same availability zones. API ECS uses http://<vpce-dns>/v1/proxy unless quarantine_proxy_url overrides it. An override does not suppress resource creation. False retains URL selection from quarantine_proxy_url or the CloudFront /v1/proxy fallback, except in private mode. The NLB and interface endpoint add costs."
  type        = bool
  default     = false

  validation {
    condition     = !var.use_deployment_mode_external_eks || !var.use_private_gateway_quarantine_proxy
    error_message = "use_private_gateway_quarantine_proxy cannot be true when use_deployment_mode_external_eks is true. External EKS mode does not create the gateway."
  }
}

variable "custom_certificate_arn" {
  description = "ARN of the ACM certificate for the custom domain"
  type        = string
  default     = null
}

variable "waf_acl_id" {
  description = "Optional WAF Web ACL ID to associate with the CloudFront distribution"
  type        = string
  default     = null
}

variable "cloudfront_price_class" {
  description = "The price class for the CloudFront distribution. See https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/PriceClass.html"
  type        = string
  default     = "PriceClass_100"
}

variable "cloudfront_origin_read_timeout" {
  description = "The read timeout (in seconds) for CloudFront origins. Defaults to 120 seconds. Increase this if long-running scorers or tools hit 504 Gateway Timeout errors on /function/invoke. Values above your account's CloudFront quota require an approved increase. This module accepts up to 600 seconds."
  type        = number
  default     = 120

  validation {
    condition     = var.cloudfront_origin_read_timeout >= 1 && var.cloudfront_origin_read_timeout <= 600
    error_message = "cloudfront_origin_read_timeout must be between 1 and 600 seconds."
  }
}

variable "cloudfront_origin_connection_attempts" {
  description = "Number of times CloudFront attempts to connect to an origin. AWS may require 1 attempt for higher origin read timeouts."
  type        = number
  default     = 3

  validation {
    condition     = var.cloudfront_origin_connection_attempts >= 1 && var.cloudfront_origin_connection_attempts <= 3 && floor(var.cloudfront_origin_connection_attempts) == var.cloudfront_origin_connection_attempts
    error_message = "cloudfront_origin_connection_attempts must be a whole number between 1 and 3."
  }
}

variable "cloudfront_minimum_protocol_version" {
  description = "Minimum TLS protocol version that CloudFront uses for HTTPS connections from viewers. Requires custom_certificate_arn to be set (CloudFront cannot set a minimum protocol version on the default certificate). When unset with a custom certificate, defaults to TLSv1.3_2025. Lower this (e.g. to TLSv1.2_2021) to support clients that cannot negotiate TLS 1.3. See https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/secure-connections-supported-viewer-protocols-ciphers.html"
  type        = string
  default     = null

  validation {
    condition = var.cloudfront_minimum_protocol_version == null ? true : contains([
      "TLSv1", "TLSv1_2016", "TLSv1.1_2016", "TLSv1.2_2018", "TLSv1.2_2019", "TLSv1.2_2021", "TLSv1.3_2025"
    ], var.cloudfront_minimum_protocol_version)
    error_message = "cloudfront_minimum_protocol_version must be one of: TLSv1, TLSv1_2016, TLSv1.1_2016, TLSv1.2_2018, TLSv1.2_2019, TLSv1.2_2021, TLSv1.3_2025."
  }

  validation {
    condition     = var.cloudfront_minimum_protocol_version == null || var.custom_certificate_arn != null
    error_message = "cloudfront_minimum_protocol_version can only be set when custom_certificate_arn is provided. CloudFront rejects a minimum protocol version on the default certificate."
  }
}

variable "service_additional_policy_arns" {
  type        = list(string)
  description = "Additional policy ARNs to attach to the main braintrust API service"
  default     = []
}

variable "brainstore_additional_policy_arns" {
  type        = list(string)
  description = "Additional policy ARNs to attach to Brainstore"
  default     = []
}

variable "lambda_version_tag_override" {
  description = "Optional override for the lambda version tag. Don't set this unless instructed by Braintrust."
  type        = string
  default     = null
}

variable "invoke_database_migrations" {
  type        = bool
  description = "Invoke MigrateDatabaseFunction during apply when its version changes. The function stays deployed either way. Set false to skip that call. To also skip migrations at API startup, set BRAINTRUST_SKIP_DB_MIGRATIONS to true in braintrust_api_extra_env_vars."
  default     = true
}

## Brainstore

variable "brainstore_default" {
  type        = string
  description = "Whether to set Brainstore as the default rather than requiring users to opt-in via feature flag."
  default     = "force"
  validation {
    condition     = contains(["true", "false", "force"], var.brainstore_default)
    error_message = "brainstore_default must be true, false, or force."
  }
}

variable "brainstore_instance_type" {
  type        = string
  description = "The instance type to use for Brainstore reader nodes. Recommended Graviton instance type with 16GB of memory and a local SSD for cache data."
  default     = "m8gd.4xlarge"
}

variable "brainstore_legacy_filesystem_tuning" {
  type        = bool
  description = "Preserve legacy ext4 formatting, mount options, and kernel settings. Set to false to enable XFS and tuned writeback and reclaim settings for Brainstore EC2 nodes."
  default     = false
}

variable "brainstore_instance_count" {
  type        = number
  description = "The number of Brainstore reader instances to provision"
  default     = 2
}

variable "brainstore_writer_instance_count" {
  type        = number
  description = "Dedicated writer count, or the minimum when backlog autoscaling is enabled."
  default     = 1
}

variable "brainstore_writer_backlog_autoscaling" {
  description = "Opt in to dedicated writer scaling on uncompacted segments per permit. Set max_capacity above the writer count. Null keeps a fixed count."
  type = object({
    max_capacity        = number
    scale_out_threshold = optional(number, 0.6)
  })
  default = null

  validation {
    condition     = var.brainstore_writer_backlog_autoscaling == null || !var.use_deployment_mode_external_eks
    error_message = "Writer backlog scaling requires dedicated EC2 writers."
  }
}

variable "brainstore_writer_instance_type" {
  type        = string
  description = "The instance type to use for the Brainstore writer nodes"
  default     = "m8gd.8xlarge"
}

variable "brainstore_automation_writer_instance_count" {
  type        = number
  description = "Legacy automation writer minimum. Used when brainstore_automation_writer_min_capacity is unset."
  default     = 0

  validation {
    condition     = var.brainstore_automation_writer_instance_count >= 0 && floor(var.brainstore_automation_writer_instance_count) == var.brainstore_automation_writer_instance_count
    error_message = "brainstore_automation_writer_instance_count must be a non-negative integer."
  }
}

variable "brainstore_automation_writer_min_capacity" {
  type        = number
  description = "Minimum automation writer count (at least 1). Set with brainstore_automation_writer_max_capacity, or omit both to use brainstore_automation_writer_instance_count."
  default     = null

  validation {
    condition     = var.brainstore_automation_writer_min_capacity == null ? true : (var.brainstore_automation_writer_min_capacity >= 1 && floor(var.brainstore_automation_writer_min_capacity) == var.brainstore_automation_writer_min_capacity)
    error_message = "brainstore_automation_writer_min_capacity must be a positive integer."
  }
}

variable "brainstore_automation_writer_max_capacity" {
  type        = number
  description = "Maximum automation writer count (at least 1). Set with brainstore_automation_writer_min_capacity, or omit both to use twice brainstore_automation_writer_instance_count."
  default     = null

  validation {
    condition     = (var.brainstore_automation_writer_min_capacity == null) == (var.brainstore_automation_writer_max_capacity == null)
    error_message = "brainstore_automation_writer_min_capacity and brainstore_automation_writer_max_capacity must both be set or both be null."
  }

  validation {
    condition     = var.brainstore_automation_writer_max_capacity == null ? true : (var.brainstore_automation_writer_max_capacity >= 1 && floor(var.brainstore_automation_writer_max_capacity) == var.brainstore_automation_writer_max_capacity)
    error_message = "brainstore_automation_writer_max_capacity must be a positive integer."
  }

  validation {
    condition     = var.brainstore_automation_writer_max_capacity == null ? true : var.brainstore_automation_writer_max_capacity >= coalesce(var.brainstore_automation_writer_min_capacity, var.brainstore_automation_writer_instance_count)
    error_message = "brainstore_automation_writer_max_capacity must be greater than or equal to the effective automation writer minimum capacity."
  }
}

variable "brainstore_automation_writer_target_cpu_utilization" {
  type        = number
  description = "Target average CPU utilization percentage for dedicated Brainstore automation writer autoscaling."
  default     = 50

  validation {
    condition     = var.brainstore_automation_writer_target_cpu_utilization >= 1 && var.brainstore_automation_writer_target_cpu_utilization <= 100
    error_message = "brainstore_automation_writer_target_cpu_utilization must be between 1 and 100."
  }
}

variable "brainstore_automation_writer_target_memory_utilization" {
  type        = number
  description = "Target average memory utilization percentage for dedicated Brainstore automation writer autoscaling."
  default     = 50

  validation {
    condition     = var.brainstore_automation_writer_target_memory_utilization >= 1 && var.brainstore_automation_writer_target_memory_utilization <= 100
    error_message = "brainstore_automation_writer_target_memory_utilization must be between 1 and 100."
  }
}

variable "brainstore_automation_writer_queue_autoscaling" {
  type        = bool
  description = "Scale dedicated Brainstore automation writers on automation queue depth and query executor headroom instead of CPU and memory. When true, brainstore_automation_writer_target_cpu_utilization and brainstore_automation_writer_target_memory_utilization are unused. Enable only with a Brainstore version that emits the automation autoscaling metrics."
  default     = false
}

variable "brainstore_automation_writer_instance_type" {
  type        = string
  description = "The instance type to use for the Brainstore automation writer nodes"
  default     = "m8gd.8xlarge"
}

variable "brainstore_extra_env_vars_automation_writer" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore automation writer nodes"
  default     = {}
}

variable "brainstore_instance_key_pair_name" {
  type        = string
  description = "The name of the key pair to use for the Brainstore instance"
  default     = null
}

variable "brainstore_port" {
  type        = number
  description = "The port to use for the Brainstore instance"
  default     = 4000
}

variable "brainstore_license_key" {
  type        = string
  description = "License value for a module-managed secret. existing_brainstore_license_key_secret takes precedence when supplied."
  default     = null
  sensitive   = true

  validation {
    condition = var.use_deployment_mode_external_eks || var.existing_brainstore_license_key_secret != null || (
      try(trimspace(var.brainstore_license_key), "") != ""
    )
    error_message = "Provide a nonempty brainstore_license_key or existing_brainstore_license_key_secret. External EKS uses Helm for license delivery."
  }
}

variable "existing_brainstore_license_key_secret" {
  description = "Existing license secret and optional KMS key. The module does not change or delete this secret."
  type = object({
    arn         = string
    kms_key_arn = optional(string)
  })
  default = null

  validation {
    condition     = var.existing_brainstore_license_key_secret == null ? true : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[0-9]{12}:secret:.+$", var.existing_brainstore_license_key_secret.arn))
    error_message = "existing_brainstore_license_key_secret.arn must be a Secrets Manager secret ARN."
  }
}

variable "brainstore_version_override" {
  type        = string
  description = "Lock Brainstore on a specific version. Don't set this unless instructed by Braintrust."
  default     = null
}

variable "brainstore_cache_file_size_reader" {
  type        = string
  description = "Optional. Override the cache file size for reader nodes (e.g., '50gb'). If not set, automatically calculates 90% of the ephemeral storage size."
  default     = null
}

variable "brainstore_cache_file_size_writer" {
  type        = string
  description = "Optional. Override the cache file size for writer nodes (e.g., '100gb'). If not set, automatically calculates 50% of the ephemeral storage size."
  default     = null
}

variable "brainstore_cache_file_size_automation_writer" {
  type        = string
  description = "Optional. Override the cache file size for automation writer nodes (e.g., '100gb'). If not set, automatically calculates 75% of the ephemeral storage size."
  default     = null
}

variable "brainstore_locks_s3_path" {
  type        = string
  description = "S3 path prefix under the Brainstore bucket for BRAINSTORE_LOCKS_URI (the path part only, not the bucket)."
  default     = "/locks"
}

variable "brainstore_etl_batch_size" {
  type        = number
  description = "The batch size for the ETL process"
  default     = null
}

variable "brainstore_wal_footer_version" {
  type        = string
  description = "This controls the WAL footer version that should be written. When set, also enables BRAINSTORE_WAL_USE_EFFICIENT_FORMAT on the API handler. Only adjust this to 'v3' after you have successfully deployed v2.x of the data plane."
  default     = "v3"
  validation {
    condition     = var.brainstore_wal_footer_version == "" || contains(["v1", "v2", "v3"], var.brainstore_wal_footer_version)
    error_message = "brainstore_wal_footer_version must be v1, v2, v3, or empty string (unset)."
  }
}

variable "skip_pg_for_brainstore_objects" {
  type        = string
  description = "Controls which object types bypass PostgreSQL and write directly to Brainstore. WARNING: This is a one-way operation. Once migrated off Postgres, objects cannot be un-migrated without downtime. When set, also enables BRAINSTORE_ASYNC_SCORING_OBJECTS / BRAINSTORE_LOG_AUTOMATIONS_OBJECTS on Brainstore nodes."
  default     = "all"
  validation {
    condition     = var.skip_pg_for_brainstore_objects == "" || var.skip_pg_for_brainstore_objects == "all" || startswith(var.skip_pg_for_brainstore_objects, "include:") || startswith(var.skip_pg_for_brainstore_objects, "exclude:")
    error_message = "skip_pg_for_brainstore_objects must be an empty string (disabled), \"all\", or start with \"include:\" or \"exclude:\"."
  }
}

variable "brainstore_enable_export" {
  type        = bool
  description = "Enable Brainstore export IAM permissions, setting to false will cause export failures due to insufficient permissions."
  default     = true
}

variable "s3_export_assume_role_arns" {
  type        = list(string)
  description = <<-EOT
    Optional allowlist of IAM role ARNs that the API handler and Brainstore roles may assume for S3 export (sts:AssumeRole with ExternalId bt:*).
    When empty (default), AssumeRole remains unrestricted (Resource "*") for backward compatibility with arbitrary export destinations.
    When set, only matching role ARNs may be assumed. Exact ARNs and IAM Resource patterns are both accepted, for example:
      ["arn:aws:iam::123456789012:role/customer-export-role", "arn:aws:iam::*:role/braintrust-export-*"]
  EOT
  default     = []

  validation {
    condition = alltrue([
      for arn in var.s3_export_assume_role_arns :
      can(regex("^arn:aws:iam::(\\*|[0-9]{12}):role/.+$", arn))
    ])
    error_message = "s3_export_assume_role_arns entries must be IAM role ARNs or ARN patterns of the form arn:aws:iam::<account-id|*>:role/<role-name-or-pattern>."
  }
}

variable "ai_gateway_bedrock_assume_role_arns" {
  type        = list(string)
  description = <<-EOT
    Optional allowlist of IAM role ARNs that the AI Gateway task role may assume for Bedrock AssumeRole auth (sts:AssumeRole with ExternalId bt:*).
    When empty (default), AssumeRole remains unrestricted (Resource "*") for backward compatibility.
    When set, only matching role ARNs may be assumed. Exact ARNs and IAM Resource patterns are both accepted, for example:
      ["arn:aws:iam::123456789012:role/braintrust-bedrock-role"]
  EOT
  default     = []

  validation {
    condition = alltrue([
      for arn in var.ai_gateway_bedrock_assume_role_arns :
      can(regex("^arn:aws:iam::(\\*|[0-9]{12}):role/.+$", arn))
    ])
    error_message = "ai_gateway_bedrock_assume_role_arns entries must be IAM role ARNs or ARN patterns of the form arn:aws:iam::<account-id|*>:role/<role-name-or-pattern>."
  }
}

variable "ai_gateway_bedrock_inference_profiles" {
  type        = map(set(string))
  default     = {}
  nullable    = false
  description = "Exact Bedrock inference profile ARNs mapped to their source and destination foundation model ARNs. The gateway task role can invoke the listed profiles, and invoke the listed models only through their corresponding profile."
}

variable "s3_vpc_endpoint_resource_org_ids" {
  type        = list(string)
  description = <<-EOT
    Optional allowlist of AWS Organization IDs for the S3 VPC gateway endpoint policy (aws:ResourceOrgID).
    Composes with s3_vpc_endpoint_resource_account_ids (union of Allow statements) so you can allow an
    org and also specific accounts (e.g. cross-org export destinations).
    When both this and s3_vpc_endpoint_resource_account_ids are empty (default), the endpoint allows all S3 traffic.

    Restricting the endpoint applies to all S3 access via the gateway (Brainstore, code bundles, lambda responses, and export).
    The current AWS account is always allowed via aws:ResourceAccount when either list is non-empty.
    When restricted, the policy also allows GetObject to:
      - the regional ECR starport layer bucket (private ECR image layers; defaults use public.ecr.aws)
      - the amazoncloudwatch-agent bucket (Brainstore user-data .deb install)
    Adding new same-region AWS-owned S3 dependencies later requires a matching endpoint exception.

    Applies to any module-managed S3 VPC gateway endpoint (main VPC when create_vpc is true, and
    quarantine VPC when enable_quarantine_vpc is true and existing_quarantine_vpc_id is unset).
    Does not modify customer-managed endpoints on existing_* VPC IDs.
  EOT
  default     = []

  validation {
    condition = alltrue([
      for org_id in var.s3_vpc_endpoint_resource_org_ids :
      can(regex("^o-[a-z0-9]{10,32}$", org_id))
    ])
    error_message = "s3_vpc_endpoint_resource_org_ids entries must be AWS Organization IDs of the form o-<10-32 lowercase alphanumeric characters>."
  }
}

variable "s3_vpc_endpoint_resource_account_ids" {
  type        = list(string)
  description = <<-EOT
    Optional allowlist of AWS account IDs for the S3 VPC gateway endpoint policy (aws:ResourceAccount).
    Composes with s3_vpc_endpoint_resource_org_ids (union of Allow statements).
    When both this and s3_vpc_endpoint_resource_org_ids are empty (default), the endpoint allows all S3 traffic.

    Restricting the endpoint applies to all S3 access via the gateway. List additional accounts that
    should be reachable (e.g. export destinations); the current AWS account is always included
    automatically when either restriction list is non-empty. When restricted, the policy also allows
    GetObject to the regional ECR starport layer bucket and the amazoncloudwatch-agent bucket.
    Adding new same-region AWS-owned S3 dependencies later requires a matching endpoint exception.

    Applies to any module-managed S3 VPC gateway endpoint (main VPC when create_vpc is true, and
    quarantine VPC when enable_quarantine_vpc is true and existing_quarantine_vpc_id is unset).
    Does not modify customer-managed endpoints on existing_* VPC IDs.
  EOT
  default     = []

  validation {
    condition = alltrue([
      for account_id in var.s3_vpc_endpoint_resource_account_ids :
      can(regex("^[0-9]{12}$", account_id))
    ])
    error_message = "s3_vpc_endpoint_resource_account_ids entries must be 12-digit AWS account IDs."
  }
}

variable "brainstore_s3_bucket_retention_days" {
  type        = number
  description = "The number of days to retain non-current S3 objects. e.g. deleted objects"
  default     = 7
}

variable "create_brainstore_s3_bucket" {
  type        = bool
  description = "Whether this module creates and manages the Brainstore S3 bucket (the default). Set to false to consume a caller-provided bucket via existing_brainstore_s3_bucket_arn; the module then creates no bucket, lifecycle, policy, encryption, versioning, ABAC, or public-access resources for it."
  default     = true
}

variable "existing_brainstore_s3_bucket_arn" {
  type        = string
  description = "ARN of an existing Brainstore S3 bucket to consume when create_brainstore_s3_bucket is false. The bucket's lifecycle is owned by the caller; this module only reads from and writes to it."
  default     = null

  validation {
    condition     = var.create_brainstore_s3_bucket ? var.existing_brainstore_s3_bucket_arn == null : var.existing_brainstore_s3_bucket_arn != null
    error_message = "existing_brainstore_s3_bucket_arn is required when create_brainstore_s3_bucket is false, and must be null when create_brainstore_s3_bucket is true."
  }

  validation {
    condition     = var.existing_brainstore_s3_bucket_arn == null ? true : can(regex("^arn:aws[a-zA-Z-]*:s3:::[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.existing_brainstore_s3_bucket_arn))
    error_message = "existing_brainstore_s3_bucket_arn must be a valid S3 bucket ARN of the form arn:aws:s3:::<bucket-name>."
  }
}

variable "existing_brainstore_s3_bucket_kms_key_arn" {
  type        = string
  description = "Optional ARN of the KMS key that encrypts the caller-provided Brainstore bucket. When set, the Brainstore and API roles are granted permission to use this key. Only valid together with existing_brainstore_s3_bucket_arn."
  default     = null

  validation {
    condition     = var.existing_brainstore_s3_bucket_kms_key_arn == null || var.existing_brainstore_s3_bucket_arn != null
    error_message = "existing_brainstore_s3_bucket_kms_key_arn requires existing_brainstore_s3_bucket_arn to be set."
  }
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

variable "brainstore_extra_env_vars" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore reader or dual use nodes"
  default     = {}
}

variable "brainstore_extra_secrets" {
  description = "Extra secrets for Brainstore EC2 nodes and dedicated compute pools. Each entry is a name plus a Secrets Manager valueFrom ARN, optionally with :json-key:stage:version-id. Every EC2 role fetches them at boot into /etc/brainstore.env. Specify a version stage or a version ID, never both. Omit both to use AWSCURRENT. EC2 accepts a single line or one JSON document. Multiline non-JSON values such as PEM files fail boot. Changing this list updates all four launch templates and rolls the fleets. Without a pinned version ID, rotation reaches nodes only at boot, so versions can differ during a rollout. Dedicated compute pools pass valueFrom through to ECS and inject the selected value verbatim. Burst readers use brainstore_burst_reader_extra_secrets. The secret must use the deployment KMS key or the default Secrets Manager key."
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default = []

  validation {
    condition = alltrue([
      for s in var.brainstore_extra_secrets : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+(:[^:]*:([^:]*:|:[^:]*))?$", s.valueFrom))
    ])
    error_message = "brainstore_extra_secrets valueFrom must be a Secrets Manager secret ARN, optionally with :json-key:stage:version-id. Set at most one of stage and version-id."
  }

  validation {
    condition = length(setintersection(toset([for s in var.brainstore_extra_secrets : s.name]), toset([
      "BRAINSTORE_LICENSE_KEY",
      "BRAINSTORE_METADATA_URI",
      "BRAINSTORE_WAL_URI",
      "BRAINSTORE_REDIS_URI",
      "BRAINSTORE_XACT_MANAGER_URI",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
      "BRAINTRUST_CUSTOM_CA_BUNDLE",
    ]))) == 0
    error_message = "Do not reuse a module-owned secret name in brainstore_extra_secrets."
  }
}

variable "brainstore_extra_env_vars_writer" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore writer nodes"
  default     = {}
}

variable "brainstore_fast_reader_instance_count" {
  type        = number
  description = "The number of dedicated fast reader nodes to create"
  default     = 2
}

variable "brainstore_fast_reader_instance_type" {
  type        = string
  description = "The instance type to use for the Brainstore fast reader nodes"
  default     = "m8gd.4xlarge"
}

variable "brainstore_extra_env_vars_fast_reader" {
  type        = map(string)
  description = "Extra environment variables to set for Brainstore fast reader nodes"
  default     = {}
}

variable "brainstore_cache_file_size_fast_reader" {
  type        = string
  description = "Optional. Override the cache file size for fast reader nodes (e.g., '50gb'). If not set, automatically calculates 90% of the ephemeral storage size."
  default     = null
}

variable "enable_brainstore_burst_readers" {
  type        = bool
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Not supported with external EKS or create_iam = false."
  default     = false

  validation {
    condition     = !var.enable_brainstore_burst_readers || !var.use_deployment_mode_external_eks
    error_message = "enable_brainstore_burst_readers is not supported with use_deployment_mode_external_eks = true."
  }

  validation {
    condition     = !var.enable_brainstore_burst_readers || var.override_brainstore_iam_role_trust_policy == null
    error_message = "enable_brainstore_burst_readers is not supported with override_brainstore_iam_role_trust_policy: the burst readers' ECS tasks must be able to assume the Brainstore role."
  }
}

variable "brainstore_burst_reader_instance_type" {
  type        = string
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Host instance type (Graviton with local NVMe)."
  default     = "m7gd.8xlarge"
}

variable "brainstore_burst_reader_min_count" {
  type        = number
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Minimum burst reader tasks, one per host."
  default     = 2

  validation {
    condition     = var.brainstore_burst_reader_min_count >= 1
    error_message = "brainstore_burst_reader_min_count must be at least 1."
  }
}

variable "brainstore_burst_reader_max_count" {
  type        = number
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Maximum burst reader tasks, one per host."
  default     = 10

  validation {
    condition     = var.brainstore_burst_reader_max_count >= var.brainstore_burst_reader_min_count
    error_message = "brainstore_burst_reader_max_count must be at least brainstore_burst_reader_min_count."
  }
}

variable "brainstore_burst_reader_network_mode" {
  type        = string
  description = "Network mode of the Brainstore burst reader tasks: host or awsvpc. awsvpc gives each task its own ENI and security group, needs monitoring_telemetry to send all signals through Pulse, and doesn't work with brainstore_writer_backlog_autoscaling. Changing it replaces the burst reader target group."
  default     = "host"
}

variable "brainstore_burst_reader_alb_idle_timeout" {
  type        = number
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Idle timeout in seconds for the burst reader ALB."
  default     = 900
}

variable "brainstore_burst_reader_deregistration_delay" {
  type        = number
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Seconds the burst reader ALB drains a stopping task."
  default     = 35
}

variable "brainstore_burst_reader_extra_env_vars" {
  type        = map(string)
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Extra non-secret environment variables for the burst readers."
  default     = {}
}

variable "brainstore_burst_reader_extra_secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  description = "Support for Brainstore burst readers. Do not set this unless instructed by support. Extra ECS secrets for the burst readers. valueFrom is a Secrets Manager ARN, optionally pinned as ARN:::version-id. The secret must use the deployment KMS key or the default Secrets Manager key."
  default     = []
}

variable "enable_brainstore_ecs_readers" {
  type        = bool
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Runs Brainstore readers on ECS behind their own internal ALB, next to the EC2 readers, and gives the API their URL. Not supported with external EKS or create_iam = false."
  default     = false

  validation {
    condition     = !var.enable_brainstore_ecs_readers || !var.use_deployment_mode_external_eks
    error_message = "enable_brainstore_ecs_readers is not supported with use_deployment_mode_external_eks = true."
  }

  validation {
    condition     = !var.enable_brainstore_ecs_readers || var.override_brainstore_iam_role_trust_policy == null
    error_message = "enable_brainstore_ecs_readers is not supported with override_brainstore_iam_role_trust_policy: the ECS readers' tasks must be able to assume the Brainstore role."
  }

  validation {
    condition     = !var.enable_brainstore_ecs_readers || var.brainstore_ecs_reader_instance_type != null
    error_message = "enable_brainstore_ecs_readers requires brainstore_ecs_reader_instance_type."
  }
}

variable "brainstore_ecs_reader_instance_type" {
  type        = string
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Host instance type (Graviton with local NVMe). Required with enable_brainstore_ecs_readers."
  default     = null
}

variable "brainstore_ecs_reader_min_count" {
  type        = number
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Minimum ECS reader tasks, one per host."
  default     = 2

  validation {
    condition     = var.brainstore_ecs_reader_min_count >= 1
    error_message = "brainstore_ecs_reader_min_count must be at least 1."
  }
}

variable "brainstore_ecs_reader_max_count" {
  type        = number
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Maximum ECS reader tasks, one per host."
  default     = 10

  validation {
    condition     = var.brainstore_ecs_reader_max_count >= var.brainstore_ecs_reader_min_count
    error_message = "brainstore_ecs_reader_max_count must be at least brainstore_ecs_reader_min_count."
  }
}

variable "brainstore_ecs_reader_cpu_target_utilization" {
  type        = number
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Average CPU utilization that ECS reader autoscaling targets."
  default     = 70
}

variable "brainstore_ecs_reader_alb_idle_timeout" {
  type        = number
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Idle timeout in seconds for the ECS reader ALB."
  default     = 900
}

variable "brainstore_ecs_reader_deregistration_delay" {
  type        = number
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Seconds the ECS reader ALB drains a stopping task."
  default     = 35
}

variable "brainstore_ecs_reader_extra_env_vars" {
  type        = map(string)
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Extra non-secret environment variables for the ECS readers. brainstore_extra_env_vars doesn't apply to them."
  default     = {}
}

variable "brainstore_ecs_reader_extra_secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  description = "Support for Brainstore ECS readers. Do not set this unless instructed by support. Extra ECS secrets for the ECS readers. valueFrom is a Secrets Manager ARN, optionally pinned as ARN:::version-id. The secret must use the deployment KMS key or the default Secrets Manager key."
  default     = []
}

variable "enable_brainstore_ecs_fast_readers" {
  type        = bool
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Runs Brainstore fast readers on ECS behind their own internal ALB, next to the EC2 fast readers, and gives the API their URL. Requires brainstore_fast_reader_instance_count > 0. Not supported with external EKS or create_iam = false."
  default     = false

  validation {
    condition     = !var.enable_brainstore_ecs_fast_readers || !var.use_deployment_mode_external_eks
    error_message = "enable_brainstore_ecs_fast_readers is not supported with use_deployment_mode_external_eks = true."
  }

  validation {
    condition     = !var.enable_brainstore_ecs_fast_readers || var.override_brainstore_iam_role_trust_policy == null
    error_message = "enable_brainstore_ecs_fast_readers is not supported with override_brainstore_iam_role_trust_policy: the ECS fast readers' tasks must be able to assume the Brainstore role."
  }

  validation {
    condition     = !var.enable_brainstore_ecs_fast_readers || var.brainstore_ecs_fast_reader_instance_type != null
    error_message = "enable_brainstore_ecs_fast_readers requires brainstore_ecs_fast_reader_instance_type."
  }

  # The API sends fast queries to the ECS fast readers only when EC2 fast readers exist.
  validation {
    condition     = !var.enable_brainstore_ecs_fast_readers || var.brainstore_fast_reader_instance_count > 0
    error_message = "enable_brainstore_ecs_fast_readers requires brainstore_fast_reader_instance_count > 0."
  }
}

variable "brainstore_ecs_fast_reader_instance_type" {
  type        = string
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Host instance type (Graviton with local NVMe). Required with enable_brainstore_ecs_fast_readers."
  default     = null
}

variable "brainstore_ecs_fast_reader_min_count" {
  type        = number
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Minimum ECS fast reader tasks, one per host."
  default     = 2

  validation {
    condition     = var.brainstore_ecs_fast_reader_min_count >= 1
    error_message = "brainstore_ecs_fast_reader_min_count must be at least 1."
  }
}

variable "brainstore_ecs_fast_reader_max_count" {
  type        = number
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Maximum ECS fast reader tasks, one per host."
  default     = 10

  validation {
    condition     = var.brainstore_ecs_fast_reader_max_count >= var.brainstore_ecs_fast_reader_min_count
    error_message = "brainstore_ecs_fast_reader_max_count must be at least brainstore_ecs_fast_reader_min_count."
  }
}

variable "brainstore_ecs_fast_reader_cpu_target_utilization" {
  type        = number
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Average CPU utilization that ECS fast reader autoscaling targets."
  default     = 70
}

variable "brainstore_ecs_fast_reader_alb_idle_timeout" {
  type        = number
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Idle timeout in seconds for the ECS fast reader ALB."
  default     = 900
}

variable "brainstore_ecs_fast_reader_deregistration_delay" {
  type        = number
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Seconds the ECS fast reader ALB drains a stopping task."
  default     = 35
}

variable "brainstore_ecs_fast_reader_extra_env_vars" {
  type        = map(string)
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Extra non-secret environment variables for the ECS fast readers. They override the fast reader defaults. brainstore_extra_env_vars_fast_reader doesn't apply to them."
  default     = {}
}

variable "brainstore_ecs_fast_reader_extra_secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  description = "Support for Brainstore ECS fast readers. Do not set this unless instructed by support. Extra ECS secrets for the ECS fast readers. valueFrom is a Secrets Manager ARN, optionally pinned as ARN:::version-id. The secret must use the deployment KMS key or the default Secrets Manager key."
  default     = []
}

variable "service_extra_env_vars" {
  type = object({
    CatchupETL               = map(string)
    BillingCron              = map(string)
    MigrateDatabaseFunction  = map(string)
    QuarantineWarmupFunction = map(string)
    AutomationCron           = map(string)
    QuarantinePrunerFunction = optional(map(string), {})
    # API ECS services. Values override braintrust_api_extra_env_vars for that service only.
    braintrust-api            = optional(map(string), {})
    braintrust-api-ingest     = optional(map(string), {})
    braintrust-api-background = optional(map(string), {})
  })
  description = "Extra environment variables to set for services. The braintrust-api, braintrust-api-ingest, and braintrust-api-background keys add non-secret variables to one API ECS service on top of braintrust_api_extra_env_vars. Use braintrust_api_extra_secrets for Secrets Manager ARNs."
  default = {
    CatchupETL               = {}
    BillingCron              = {}
    MigrateDatabaseFunction  = {}
    QuarantineWarmupFunction = {}
    AutomationCron           = {}
    QuarantinePrunerFunction = {}
  }

  validation {
    condition = length(setintersection(keys(merge(
      var.service_extra_env_vars["braintrust-api"],
      var.service_extra_env_vars["braintrust-api-ingest"],
      var.service_extra_env_vars["braintrust-api-background"],
      )), toset([
      "BRAINSTORE_LICENSE_KEY",
      "NATIVE_INFERENCE_SECRET_KEY",
      "LAUNCHDARKLY_SDK_KEY",
      "DD_API_KEY",
      "FUNCTION_SECRET_KEY",
      "SERVICE_TOKEN_SECRET_KEY",
      "PG_URL",
      "REDIS_URL",
      "CRON_OVERRIDE_SECRET_KEY",
    ]))) == 0
    error_message = "Do not set secret-shaped keys in the braintrust-api, braintrust-api-ingest, or braintrust-api-background entries of service_extra_env_vars. Use braintrust_api_extra_secrets for consumer secrets, or brainstore_license_key / existing_brainstore_license_key_secret for the license."
  }
}

variable "internal_observability_api_key" {
  type        = string
  description = "Support for internal observability agent. Do not set this unless instructed by support. existing_internal_observability_api_key_secret takes precedence when set."
  default     = ""
  sensitive   = true
}

variable "internal_observability_api_ecs_agent_enabled" {
  type        = bool
  description = "Whether API ECS tasks with internal observability run the Datadog Agent sidecar."
  default     = true
  nullable    = false
}

variable "internal_observability_gateway_agent_enabled" {
  type        = bool
  description = "Whether Gateway tasks with internal observability run the Datadog Agent sidecar. Without it, the Gateway sends all OTLP to Pulse."
  default     = true
  nullable    = false
}

variable "internal_observability_loop_runtime_agent_enabled" {
  type        = bool
  description = "Whether Loop Runtime tasks with internal observability run the Datadog Agent sidecar."
  default     = true
  nullable    = false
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

variable "internal_observability_trace_disabled_plugins" {
  type        = string
  description = "Support for internal observability agent. Do not set this unless instructed by support."
  default     = ""
}

variable "existing_internal_observability_api_key_secret" {
  description = "Support for internal observability agent. Do not set this unless instructed by support. Existing Secrets Manager secret that holds the internal observability API key. Takes precedence over internal_observability_api_key. The module reads the secret but does not change or delete it. The secret must use the deployment KMS key or the default Secrets Manager key."
  type = object({
    arn = string
  })
  default = null

  validation {
    condition     = var.existing_internal_observability_api_key_secret == null ? true : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[0-9]{12}:secret:.+$", var.existing_internal_observability_api_key_secret.arn))
    error_message = "existing_internal_observability_api_key_secret.arn must be a Secrets Manager secret ARN."
  }
}

variable "permissions_boundary_arn" {
  type        = string
  description = "ARN of the IAM permissions boundary to apply to all IAM roles created by this module"
  default     = null
}

variable "create_iam" {
  type        = bool
  description = <<-EOT
    Create the module's IAM roles, policies and instance profiles. Set false for a new stack whose security team creates that IAM separately by running modules/iam on its own. The module then creates no IAM, no Lambda permissions and no S3 bucket policies. It looks up each role and instance profile by name, or by an ARN in existing_iam, and fails the plan unless every one carries BraintrustIAMOwner = "customer". The module creates and owns everything else.
    This is for new stacks only. A stack that has applied this module once can't change create_iam in either direction, because terraform_data.iam_ownership_mode fails any plan that changes it. Changing it would destroy the roles that a stack created, or leave a stack with no IAM, and that stops every workload. A plain terraform destroy still works.
    External IAM mode needs ECS ingress and supplied networking, and it rejects several features and inputs. See MIGRATION_V8.md for the full list, the names, and the standalone call that your security team runs.
  EOT
  default     = true
  nullable    = false

  validation {
    condition     = var.create_iam || !var.use_deployment_mode_external_eks
    error_message = "create_iam = false doesn't support external EKS. The Helm deployment owns its pod identity and trust."
  }

  validation {
    condition     = var.create_iam || !var.enable_loop_runtime
    error_message = "create_iam = false doesn't support Loop or MicroVM. Their IAM and endpoint policies are generated from resources that a later apply creates."
  }

  validation {
    condition     = var.create_iam || !(var.enable_braintrust_support_logs_access || var.enable_braintrust_support_shell_access)
    error_message = "create_iam = false doesn't support remote support or the bastion. Their roles trust fixed Braintrust principals, which needs a security review first."
  }

  validation {
    condition     = var.create_iam || !var.create_vpc
    error_message = "create_iam = false doesn't support a managed main VPC. Set create_vpc = false and supply existing_vpc_id and the existing subnet IDs."
  }

  validation {
    condition = var.create_iam || !var.enable_quarantine_vpc || !(
      var.enable_private_dataplane
      ? var.create_quarantine_api_access
      : var.use_private_gateway_quarantine_proxy
    )
    error_message = "create_iam = false doesn't support quarantine PrivateLink. Endpoint service admission follows the load balancer that the same apply creates."
  }

  validation {
    condition = var.create_iam || (
      var.override_api_iam_role_trust_policy == null
      && var.override_brainstore_iam_role_trust_policy == null
      && var.permissions_boundary_arn == null
      && length(var.service_additional_policy_arns) == 0
      && length(var.brainstore_additional_policy_arns) == 0
    )
    error_message = "create_iam = false doesn't support override_api_iam_role_trust_policy, override_brainstore_iam_role_trust_policy, permissions_boundary_arn, service_additional_policy_arns or brainstore_additional_policy_arns. Your security team sets trust, boundaries and extra policies on the roles it creates."
  }

  # These two only set permission scopes in role policies, which this module doesn't write
  # in external mode. Your security team passes them to modules/iam instead.
  validation {
    condition     = var.create_iam || (length(var.s3_export_assume_role_arns) == 0 && length(var.ai_gateway_bedrock_assume_role_arns) == 0)
    error_message = "create_iam = false doesn't support s3_export_assume_role_arns or ai_gateway_bedrock_assume_role_arns, because they only set permission scopes that this module doesn't write. Your security team passes them to modules/iam on its standalone call."
  }

  validation {
    condition     = var.create_iam || length(var.ai_gateway_bedrock_inference_profiles) == 0
    error_message = "With create_iam = false, set ai_gateway_bedrock_inference_profiles in the standalone modules/iam call."
  }

  # These only shape the trust that the module generates, which it doesn't render in external mode.
  validation {
    condition     = var.create_iam || (!var.enable_eks_pod_identity && !var.enable_eks_irsa && var.existing_eks_cluster_arn == null && var.eks_namespace == null)
    error_message = "create_iam = false doesn't support enable_eks_pod_identity, enable_eks_irsa, existing_eks_cluster_arn or eks_namespace, because they only shape role trust that this module doesn't render. Your security team sets trust on the roles it creates."
  }
}

variable "override_iam_names" {
  type        = map(map(string))
  description = <<-EOT
    External IAM mode only. Sparse name and path overrides for the roles and the Brainstore instance profile that the module looks up. The key is "role.<key>" or "instance_profile.brainstore", and an entry accepts "name" and "path". A field you leave out keeps its default, which comes from deployment_name. Pass the same map to modules/iam when your security team runs it on its own, so the names it creates are the names this module looks up. Must be empty when create_iam is true.
    Example: { "role.api_handler" = { name = "example-api", path = "/security/" } }
  EOT
  default     = {}
  nullable    = false

  validation {
    condition     = !var.create_iam || length(var.override_iam_names) == 0
    error_message = "override_iam_names is only valid when create_iam is false. The module chooses the names of the IAM it creates."
  }
}

variable "existing_iam" {
  type        = map(map(string))
  description = <<-EOT
    External IAM mode only. Exact references for roles, and the Brainstore instance profile, that a lookup by name can't find. The key is "role.<key>" or "instance_profile.brainstore". A role entry accepts "arn", and the instance profile entry accepts "arn" or "name". The module reads each reference back and applies the same ownership checks as a lookup by name. Must be empty when create_iam is true.
    Example: { "role.gateway_task" = { arn = "arn:aws:iam::123456789012:role/security/example-gateway" } }
  EOT
  default     = {}
  nullable    = false

  validation {
    condition     = !var.create_iam || length(var.existing_iam) == 0
    error_message = "existing_iam is only valid when create_iam is false. The module creates the IAM it needs."
  }
}

variable "use_deployment_mode_external_eks" {
  description = "Enable EKS deployment mode. When true, disables the Lambda, EC2, ECS, and ingress submodules. It assumes an EKS deployment is being done outside of terraform."
  type        = bool
  default     = false
}

variable "existing_eks_cluster_arn" {
  description = "Optional. ARN of an existing EKS cluster to use. This is used to further restrict the trust policy for IRSA and Pod Identity for the Braintrust IAM roles. When not specified, IRSA is disabled and any EKS cluster can use Pod Identity to assume Braintrust roles."
  type        = string
  default     = null
}

variable "eks_namespace" {
  description = "Optional. Namespace to use for the EKS cluster. This is used to restrict the trust policy of IRSA and Pod Identity for the Braintrust IAM roles."
  type        = string
  default     = null
}

variable "enable_eks_pod_identity" {
  description = "Optional. If you are using EKS this will enable EKS Pod Identity for the Braintrust IAM roles."
  type        = bool
  default     = false
}

variable "enable_eks_irsa" {
  description = "Optional. If you are using EKS this will enable IRSA for the Braintrust IAM roles."
  type        = bool
  default     = false
}

variable "enable_brainstore_ec2_ssm" {
  description = "Optional. true will enable ssm (session manager) for the brainstore EC2s. Helpful for debugging without changing firewall rules"
  type        = bool
  default     = false
}

variable "custom_tags" {
  description = "Custom tags to apply to all created resources. The BraintrustIAMOwner key (in any letter case) is reserved for the module and can't be set."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    # Tag keys on IAM roles and users are case-insensitive, so a differently cased key would collide with the owner tag.
    condition     = !contains([for key in keys(var.custom_tags) : lower(key)], "braintrustiamowner")
    error_message = "custom_tags must not contain the BraintrustIAMOwner key, in any letter case. It's reserved for module-managed IAM ownership and is set to \"braintrust\" on every IAM role, managed policy and instance profile the module creates."
  }
}

variable "brainstore_custom_post_install_script" {
  type        = string
  description = "Optional custom bash script to run at the end of the Brainstore user-data script for additional setup or configuration. Supports multi-line scripts. For complex scripts, it's recommended to store the script in a separate file and load it using file() or templatefile(). Example: file(\"$${path.module}/scripts/brainstore-post-install.sh\")"
  default     = ""
}

variable "override_api_iam_role_trust_policy" {
  type        = string
  description = "Advanced: If provided, this will completely replace the trust policy for the API handler IAM role. Must be a valid JSON string representing the IAM trust policy document."
  default     = null
}

variable "override_brainstore_iam_role_trust_policy" {
  type        = string
  description = "Advanced: If provided, this will completely replace the trust policy for the Brainstore IAM role. Must be a valid JSON string representing the IAM trust policy document."
  default     = null
}
variable "diagnostics_transcript_log_group_name" {
  description = "Optional existing CloudWatch log group in this account and region for protected SSM and ECS Exec transcripts. The bootstrap owns the group. Null preserves existing logging and permissions; session enablement flags remain independent."
  type        = string
  default     = null

  validation {
    condition     = var.diagnostics_transcript_log_group_name == null ? true : can(regex("^[A-Za-z0-9_./#-]{1,512}$", var.diagnostics_transcript_log_group_name))
    error_message = "diagnostics_transcript_log_group_name must be a nonempty exact CloudWatch log group name, without wildcards."
  }
}
