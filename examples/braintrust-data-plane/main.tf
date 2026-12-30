# tflint-ignore-file: terraform_module_pinned_source

module "braintrust-data-plane" {
  # Optional existing bootstrap-owned SSM/ECS transcript destination.
  # Does not enable sessions by itself. See docs/diagnostics-transcripts.md.
  # diagnostics_transcript_log_group_name = "/braintrust-byoc/example/diagnostics"
  source = "github.com/braintrustdata/terraform-braintrust-data-plane"
  # Append '?ref=<version_tag>' to lock to a specific version of the module.

  ### Examples below are shown with the module defaults. You do not have to uncomment them
  ### unless you want to change the default value.
  ### The default values are for production-sized deployments.

  # This is primarily used for tagging and naming resources in your AWS account.
  # Do not change this after deployment. RDS and S3 resources can not be renamed.
  deployment_name              = "braintrust"
  ai_gateway_usage_signing_key = null

  # Braintrust org to allow by name. For multi-org or ID-only access, use "*"
  # and set primary_org_name for service-token management.
  braintrust_org_name = "your-org-name"

  # Required when braintrust_org_name is "*", or when it is unset/empty.
  primary_org_name = "your-org-name"

  # Optional comma-separated Braintrust Org ID allowlist (IDs, not org names).
  # Example: "00000000-0000-4000-8000-000000000001,00000000-0000-4000-8000-000000000002"
  # If braintrust_org_name is a specific name, include that org's ID here for forward compatibility.
  allowed_org_ids = ""

  # Optional BTQL query.read audit logging by Braintrust Org ID.
  # Strict mode writes audit rows before returning query results.
  # Best-effort mode writes audit rows asynchronously and logs failures.
  # btql_audit_logs_strict_org_ids      = []
  # btql_audit_logs_best_effort_org_ids = []

  # Hosted voice sessions are enabled by default.
  # enable_voice_sessions = false

  enable_loop_runtime    = false
  enable_sandbox_service = true
  # Use a dedicated KMS key with a compatible Loop runtime to preserve the sandbox CA across restores.
  # Keep this enabled while any checkpoints depend on the key, even when Loop is disabled.
  # create_loop_runtime_sandbox_ca_key = true
  # Or supply your own key instead:
  # existing_loop_runtime_sandbox_ca_kms_key = { arn = "arn:aws:kms:us-east-1:123456789012:key/..." }
  # When first enabling Loop, use existing_sandbox_filesystems_bucket_arn only
  # for a bucket this module has never managed. Switching later can destroy the
  # managed bucket. For SSE-KMS, also set existing_sandbox_filesystems_bucket_kms_key_arn.
  # Loop sandboxes default to Sandbox Service (Firecracker). Stacks still on
  # Lambda MicroVMs pin the v7 values before upgrading; see MIGRATION_V8.md.
  create_sandbox_service                     = true
  create_loop_runtime_microvm                = false
  sandbox_worker_instance_types              = ["c8id.2xlarge", "c8id.4xlarge", "c8id.8xlarge", "c8id.12xlarge", "c8id.16xlarge"]
  sandbox_checkpoint_retention_days          = 14
  sandbox_service_operator_role_arn          = null
  sandbox_service_authorized_security_groups = {}
  # With create_vpc = false, supply three dedicated worker subnets.
  sandbox_service_existing_private_subnet_1_id = null
  sandbox_service_existing_private_subnet_2_id = null
  sandbox_service_existing_private_subnet_3_id = null

  # Managed sandbox VPC only; accepts /16 through /21 and creates six /24 subnets.
  # loop_runtime_sandbox_vpc_cidr = "10.255.0.0/16"

  ### Postgres configuration
  # Optional connection override. Omit either field to keep using the
  # corresponding module-managed database value.
  # postgres_connection_override = {
  #   host                   = "database.example.internal"
  #   credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-AbCdEf"
  # }

  # Changing this will incur a short downtime.
  postgres_instance_type = "db.r8g.2xlarge"

  # Initial storage size (in GB) for the RDS instance.
  postgres_storage_size = 1000
  # Maximum storage size (in GB) to allow the RDS instance to auto-scale to.
  postgres_max_storage_size = 10000

  # Storage type for the RDS instance. Recommended io2 for large production deployments.
  postgres_storage_type = "gp3"

  # Storage IOPS for the RDS instance. Only applicable if storage_type is io1, io2, or gp3.
  # Recommended 15000 for production.
  postgres_storage_iops = 15000

  # Throughput for the RDS instance. Only applicable if storage_type is gp3.
  # Recommended 500 for production if you are using gp3. Leave blank for io1 or io2
  postgres_storage_throughput = 500

  # PostgreSQL engine version for the RDS instance.
  postgres_version = "15"

  # Automatic upgrades of PostgreSQL minor engine version.
  # If true, AWS will automatically upgrade the minor version of the PostgreSQL engine for you.
  # Note: Don't include the minor version in your postgres_version if you want to use this.
  # If false, you will need to manually upgrade the minor version of the PostgreSQL engine.
  postgres_auto_minor_version_upgrade = true

  # Additional or overriding RDS parameter group values, in RDS units.
  # Static parameters need apply_method = "pending-reboot".
  # postgres_parameters = {
  #   max_wal_size = { value = "16384" }
  # }

  # Multi-AZ RDS instance. Enabling increases cost but provides higher availability.
  # Recommended for critical production environments. Doubles the cost of the RDS instance.
  # postgres_multi_az                     = false

  # Daily window (UTC) during which automated RDS backups are created. Format: hh24:mi-hh24:mi.
  # postgres_backup_window = "00:00-00:30"

  # Weekly window (UTC) during which RDS system maintenance can occur. Format: ddd:hh24:mi-ddd:hh24:mi.
  # Default is Mon 08:00-11:00 UTC (12am-3am PST).
  # postgres_maintenance_window = "Mon:08:00-Mon:11:00"

  ### Brainstore configuration
  # The module uses the supplied secret object or stores the license value in a new secret.
  brainstore_license_key                 = var.brainstore_license_key
  existing_brainstore_license_key_secret = var.existing_brainstore_license_key_secret

  # The number of Brainstore reader instances to provision
  # Recommended Graviton instance type with 16GB of memory
  brainstore_instance_count = 2
  brainstore_instance_type  = "m8gd.4xlarge"

  # The number of Brainstore fast reader instances to provision
  # Recommended Graviton instance type with 16GB of memory
  brainstore_fast_reader_instance_count = 2
  brainstore_fast_reader_instance_type  = "m8gd.4xlarge"

  # The number of dedicated Brainstore writer nodes to create
  # Recommended Graviton instance type with 32GB of memory
  brainstore_writer_instance_count = 1
  brainstore_writer_instance_type  = "m8gd.8xlarge"
  # brainstore_writer_backlog_autoscaling = { max_capacity = 8, scale_out_threshold = 0.6 }

  # Automation writers are optional. Enable only when instructed by Braintrust.
  brainstore_automation_writer_instance_count = 0
  # Set both bounds to enable autoscaling:
  # brainstore_automation_writer_min_capacity = 1
  # brainstore_automation_writer_max_capacity = 4
  # Targets apply only when the automation writer pool is enabled.
  brainstore_automation_writer_target_cpu_utilization    = 50
  brainstore_automation_writer_target_memory_utilization = 50
  # Set to true to scale on automation queue depth instead of CPU and memory.
  brainstore_automation_writer_queue_autoscaling = false

  ### Redis configuration
  # Reuse a subnet group in the data plane VPC; null creates one (default).
  # Changing the subnet group name on an existing deployment replaces Redis.
  # existing_elasticache_subnet_group_name = null

  # Default is acceptable for typical production deployments.
  redis_instance_type = "cache.r7g.large"

  # Engine and version. Valkey requires use_redis_replication_group = true and
  # redis_version set to a Valkey version such as "8.2". See the README before
  # changing an existing deployment.
  # redis_engine = "redis"
  redis_version = "7.0"

  ### Tagging
  # Optionally add any custom AWS tags you want to apply to all resources created by the module
  #  custom_tags = {
  #    CustomTagKey = "SomeValue"
  #  }
  #

  ### IAM ownership
  # New deployments only: set create_iam = false when your security team creates
  # the IAM roles and the Brainstore instance profile. The module then looks them
  # up and writes no IAM, no S3 bucket policy and no Lambda permission. It can't be
  # changed on an existing stack. See examples/braintrust-data-plane-external-iam.
  # create_iam = false

  ### S3 Block Public Access
  # New deployments only: skip bucket Block Public Access configuration when
  # customer controls own protection. Do not change this on an existing stack.
  # manage_s3_public_access_block = false

  ### Network configuration
  # WARNING: You should choose these values carefully after discussing with your networking team.
  # Changing a primary VPC CIDR after deployment requires a rebuild.

  # CIDR block for the VPC. The core Braintrust services will be deployed in this VPC.
  # You might need to adjust this so it does not conflict with any other VPC CIDR blocks you intend to peer with Braintrust.
  # vpc_cidr = "10.175.0.0/21"

  # Optional example for a module-managed VPC. Keep your deployed vpc_cidr and
  # pick a private /19 that does not overlap existing VPC CIDRs or conflict with routes.
  # vpc_api_task_secondary_cidr = "10.175.32.0/19"

  # CIDR block for the Quarantined VPC. This is used to run user defined functions in an isolated environment.
  # You might need to adjust this so it does not conflict with any other VPC CIDR blocks you intend to peer with Braintrust
  # quarantine_vpc_cidr                   = "10.175.8.0/21"

  # SSM endpoints are created when enable_brainstore_ec2_ssm is true.
  # Set false only when SSM connectivity is provided separately.
  # create_ssm_vpc_endpoints = true

  # Secrets Manager endpoint is enabled by default in a module-managed main VPC.
  # Adds interface endpoint charges; Private DNS redirects regional API calls.
  # create_secrets_manager_vpc_endpoint = false # Opt out.

  # VPC Flow Logs (disabled by default; only applied to VPCs this module creates).
  # Configure the main and quarantine VPCs separately.
  #
  # Option A - write to your own S3 bucket. Attach a destination bucket policy
  # that grants delivery.logs.amazonaws.com s3:PutObject and s3:GetBucketAcl
  # before enabling this, or CreateFlowLogs succeeds and no objects arrive.
  # See the module README "VPC Flow Logs" section.
  # main_vpc_flow_log = {
  #   enabled         = true
  #   traffic_type    = "ALL" # ALL | ACCEPT | REJECT
  #   destination_arn = "arn:aws:s3:::my-flow-logs-bucket"
  # }
  #
  # Option B - let the module create and manage a dedicated S3 bucket (leave destination_arn unset).
  # Encrypted with the data-plane KMS key unless you set kms_key_arn to a different CMK.
  # After objects exist, disable/destroy fails with BucketNotEmpty unless you empty
  # the bucket or remove it from Terraform state first. Full stack destroy must
  # also keep the encrypting KMS key. See the module README.
  # main_vpc_flow_log = {
  #   enabled = true
  # }
  #
  # Option C - write to CloudWatch Logs (module creates the log group + IAM role):
  # main_vpc_flow_log = {
  #   enabled           = true
  #   destination_type  = "cloud-watch-logs"
  #   retention_in_days = 365
  # }
  #
  # quarantine_vpc_flow_log = {
  #   enabled = true
  # }


  ### Advanced configuration

  # Opt in to quarantine → module-managed Gateway PrivateLink. Default false.
  # Creating the path requires enable_quarantine_vpc; VPCs
  # may each be managed or existing, with private subnets in matching AZs.
  # API ECS receives the URL. External EKS requires this flag to remain false.
  # An explicit quarantine_proxy_url wins without suppressing resource creation.
  # The global gateway origin skips this path; see the variable for exceptions.
  # use_private_gateway_quarantine_proxy = false
  # quarantine_proxy_url                 = null

  ### CloudFront origin settings
  # Increase only after AWS raises the CloudFront origin response timeout quota
  # for your account. AWS may require one connection attempt at higher timeouts.
  # cloudfront_origin_read_timeout       = 600
  # cloudfront_origin_connection_attempts = 1

  ### CloudFront TLS configuration
  # Minimum TLS protocol version CloudFront negotiates with viewers. Requires
  # custom_certificate_arn to be set (Terraform errors otherwise), defaults to
  # TLSv1.3_2025 when left unset, and is distribution-wide. Lower this (e.g. to
  # "TLSv1.2_2021") only if you have clients that cannot negotiate TLS 1.3.
  # cloudfront_minimum_protocol_version = "TLSv1.2_2021"

  # URL-security controls for externally supplied outbound HTTP URLs.
  # "reject" blocks user-supplied URLs that resolve to private or reserved
  # addresses. Leaving it unset uses the application default of "warn", which
  # logs and allows them. If users need private destinations such as
  # self-hosted models or internal MCP servers, allow-list narrow /32 CIDRs in
  # url_security_allow_cidrs. Never allow-list the Brainstore subnets.
  unsafe_url_request_mode = "reject"
  # url_security_dns_servers = "1.1.1.1,8.8.8.8"
  # url_security_allow_cidrs = "10.0.0.15/32"

  # Optional Secrets Manager secrets containing the JSON keyrings for
  # FUNCTION_SECRET_KEY and SERVICE_TOKEN_SECRET_KEY. Omit to keep legacy keys.
  # Encrypt these secrets with the deployment's KMS key. After secret updates,
  # apply Terraform, redeploy ECS tasks, and refresh Brainstore instances.
  # function_secret_keys = {
  #   secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-function-keys-AbCdEf"
  # }
  # service_token_secret_keys = {
  #   secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-service-token-keys-AbCdEf"
  # }

  # Optional custom CA bundle for outbound HTTPS from API ECS, Brainstore EC2,
  # and Gateway ECS. The secret value must contain PEM-encoded CA certificates.
  # Set the KMS key ARN only when the secret uses a customer-managed key instead
  # of the default Secrets Manager key.
  # custom_ca_bundle_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-custom-ca-AbCdEf"
  # custom_ca_bundle_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"

  # Uncomment these to set extra environment variables for the services.
  # Only use this when instructed to by the Braintrust team.
  # Non-secret env only. Put Secrets Manager ARNs in *_extra_secrets.
  # ai_gateway_extra_env_vars = {
  #   NATIVE_INFERENCE_ENVIRONMENT = "eu"
  # }
  # ai_gateway_extra_secrets = [
  #   {
  #     name      = "NATIVE_INFERENCE_SECRET_KEY"
  #     valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:native-inference-AbCdEf"
  #     # Pin a version to roll the service on rotate:
  #     # valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:native-inference-AbCdEf:::01234567-89ab-cdef-0123-456789abcdef"
  #   }
  # ]
  # braintrust_api_extra_secrets = [
  #   {
  #     name      = "LAUNCHDARKLY_SDK_KEY"
  #     valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:launchdarkly-XyZ123"
  #   }
  # ]
  # loop_runtime_extra_secrets and brainstore_extra_secrets use the same
  # list of name and valueFrom pairs shown above.
  # brainstore_extra_env_vars = {}
  #
  # brainstore_extra_env_vars_writer = {}
  #
  # service_extra_env_vars = {
  #   BillingCron              = {}
  #   CatchupETL               = {}
  #   MigrateDatabaseFunction  = {}
  #   QuarantineWarmupFunction = {}
  #   AutomationCron           = {}
  #   # Optional per-service API ECS overrides, applied on top of braintrust_api_extra_env_vars.
  #   braintrust-api            = {}
  #   braintrust-api-ingest     = {}
  #   braintrust-api-background = {}
  # }


  ### S3 CORS configuration
  # Additional CORS origins for the code bundle and lambda responses buckets.
  # Use s3_additional_allowed_origins to apply the same origins to both buckets,
  # or set per-bucket vars to scope an origin to just one bucket. Values from all
  # three are merged. Supports wildcards in the domain name.
  # s3_additional_allowed_origins                  = ["https://app.example.com"]
  # s3_code_bundle_additional_allowed_origins      = []
  # s3_lambda_responses_additional_allowed_origins = []

  # Opt-in: S3 server access logging for the brainstore, code-bundle, and
  # lambda-responses buckets. Attach the destination bucket policy (grant
  # s3:PutObject to logging.s3.amazonaws.com) before enabling this. Destination
  # must use SSE-S3 (AES256), not SSE-KMS. See the module README "S3 Server
  # Access Logging" section for the required order and policy.
  # s3_server_access_logging = {
  #   bucket = "your-audit-logs-bucket"
  #   prefix = "braintrust/"
  # }

  # Opt-in: bound S3 export AssumeRole to approved role ARNs or IAM patterns (default: unrestricted).
  # s3_export_assume_role_arns = [
  #   "arn:aws:iam::123456789012:role/customer-export-role",
  #   "arn:aws:iam::*:role/braintrust-export-*",
  # ]

  # Opt-in: let the API role read caller-owned buckets that traces link to as external
  # attachments (s3:GetObject only, plus kms:Decrypt through S3 for SSE-KMS buckets).
  # Buckets and keys in another account must also grant the API role in their policies.
  # external_attachment_s3_bucket_arns           = ["arn:aws:s3:::your-attachment-bucket"]
  # external_attachment_s3_bucket_kms_key_arns   = ["arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"]

  # Opt-in: bound AI Gateway Bedrock AssumeRole to approved role ARNs or IAM patterns (default: unrestricted).
  # ai_gateway_bedrock_assume_role_arns = ["arn:aws:iam::123456789012:role/braintrust-bedrock-role"]

  # Optional direct gateway task-role access to a Bedrock inference profile.
  # List the profile's source and destination foundation model ARNs.
  # ai_gateway_bedrock_inference_profiles = {
  #   "arn:aws:bedrock:eu-west-1:123456789012:inference-profile/eu.anthropic.claude-opus-5-5" = [
  #     for region in ["eu-central-1", "eu-north-1", "eu-south-1", "eu-south-2", "eu-west-1", "eu-west-3"] :
  #     "arn:aws:bedrock:${region}::foundation-model/anthropic.claude-opus-5-5"
  #   ]
  # }

  # Opt-in: restrict S3 VPC gateway endpoint (org and account lists compose; empty = unrestricted).
  # Current account is always allowed. When restricted, ECR starport + CloudWatch agent GetObject
  # exceptions are added automatically. Applies to any module-managed S3 VPC endpoint
  # (main and/or quarantine); does not modify customer-managed existing_* VPC endpoints.
  # s3_vpc_endpoint_resource_org_ids     = ["o-xxxxxxxxxx"]
  # s3_vpc_endpoint_resource_account_ids = ["123456789012"]

  # Optional: freeze the KMS key. Turn it on in an apply after the one that creates the key, and
  # after the v8 upgrade on an existing stack. See MIGRATION_V8.md.
  # enable_kms_key_freeze = true

  ### Braintrust Remote Support

  # Enable sharing of Cloudwatch logs with Braintrust staff
  # enable_braintrust_support_logs_access = true

  # Enable Bastion SSH access for Braintrust staff. This will create a bastion host and a security group that allows EC2 instance connect access from the Braintrust IAM Role.
  # enable_braintrust_support_shell_access = true
}
