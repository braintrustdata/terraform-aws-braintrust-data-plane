# tflint-ignore-file: terraform_module_pinned_source

module "braintrust-data-plane" {
  # Optional existing bootstrap-owned SSM/ECS transcript destination.
  # Does not enable sessions by itself. See docs/diagnostics-transcripts.md.
  # diagnostics_transcript_log_group_name = "/braintrust-byoc/example/diagnostics"
  source = "github.com/braintrustdata/terraform-braintrust-data-plane"
  # Append '?ref=<version_tag>' to lock to a specific version of the module.

  ### This example is configured for sandbox/evaluation deployments with smaller
  ### instance types and simplified infrastructure. See the production example
  ### (examples/braintrust-data-plane/) for production-sized defaults.

  # IMPORTANT: Each deployment in the same AWS account must have a unique name.
  # Use a short prefix + your name or identifier (max 18 characters).
  # Do not change this after deployment. RDS and S3 resources can not be renamed.
  deployment_name              = "bt-sandbox"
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
  # Loop sandboxes default to Sandbox Service (Firecracker). Stacks still on
  # Lambda MicroVMs pin the v7 values before upgrading; see MIGRATION_V8.md.
  create_sandbox_service                     = true
  create_loop_runtime_microvm                = false
  sandbox_worker_instance_types              = ["c8id.2xlarge", "c8id.4xlarge", "c8id.8xlarge", "c8id.12xlarge", "c8id.16xlarge"]
  sandbox_checkpoint_retention_days          = 14
  sandbox_service_operator_role_arn          = null
  sandbox_service_authorized_security_groups = {}
  # With create_vpc = false, supply three dedicated worker subnets.
  # Set false when another stack manages their ACL associations.
  sandbox_service_manage_existing_subnet_network_acl = true
  sandbox_service_existing_private_subnet_1_id       = null
  sandbox_service_existing_private_subnet_2_id       = null
  sandbox_service_existing_private_subnet_3_id       = null

  # Managed sandbox VPC only; accepts /16 through /21 and creates six /24 subnets.
  # loop_runtime_sandbox_vpc_cidr = "10.255.0.0/16"

  ### Tagging
  # Recommended: tag resources with your name/team for identification in shared accounts.
  # custom_tags = {
  #   Owner = "Your Name"
  #   Team  = "Your Team"
  # }

  ### Postgres configuration
  # Optional connection override. Omit either field to keep using the
  # corresponding module-managed database value.
  # postgres_connection_override = {
  #   host                   = "database.example.internal"
  #   credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-AbCdEf"
  # }

  postgres_instance_type = "db.r8g.large"

  # Smaller storage for sandbox
  postgres_storage_size     = 100
  postgres_max_storage_size = 500

  postgres_storage_type = "gp3"
  # RDS PostgreSQL only allows explicit gp3 IOPS/throughput when storage is >= 400 GiB.
  # Leave these unset so the 100 GiB sandbox instance uses gp3 baseline performance.
  postgres_storage_iops       = null
  postgres_storage_throughput = null

  postgres_version                    = "15"
  postgres_auto_minor_version_upgrade = true

  # Additional or overriding RDS parameter group values, in RDS units.
  # Static parameters need apply_method = "pending-reboot".
  # postgres_parameters = {
  #   max_wal_size = { value = "16384" }
  # }

  # Daily window (UTC) for automated RDS backups (hh24:mi-hh24:mi) and weekly maintenance
  # window (ddd:hh24:mi-ddd:hh24:mi). Defaults shown; override to shift the schedule.
  # postgres_backup_window      = "00:00-00:30"
  # postgres_maintenance_window = "Mon:08:00-Mon:11:00"

  # Disable deletion protection so `terraform destroy` works without manual intervention.
  # Do NOT set this in production.
  DANGER_disable_database_deletion_protection = true

  ### Brainstore configuration
  # The module uses the supplied secret object or stores the license value in a new secret.
  brainstore_license_key                 = var.brainstore_license_key
  existing_brainstore_license_key_secret = var.existing_brainstore_license_key_secret

  # Single reader and writer, downsized for sandbox.
  # IMPORTANT: Brainstore requires instance types with local NVMe storage.
  # Compatibility for Graviton5 instances is being validated.
  # Graviton NVMe families include: m8gd, c8gd, r8gd, m7gd, c7gd, r7gd.
  # Other compatible families include: c5d, m5d, i3, i4i.
  # Families without local storage (e.g., m8g, c8g, r8g, t3, m5, c5) will fail.
  brainstore_instance_count = 1
  brainstore_instance_type  = "m8gd.xlarge"

  brainstore_writer_instance_count = 1
  brainstore_writer_instance_type  = "m8gd.xlarge"
  # brainstore_writer_backlog_autoscaling = { max_capacity = 8, scale_out_threshold = 0.6 }

  # Disable fast reader and automation writer pools to reduce costs in sandbox.
  brainstore_fast_reader_instance_count       = 0
  brainstore_automation_writer_instance_count = 0

  ### WARNING: skip_pg_for_brainstore_objects is safe for fresh sandbox deployments
  ### but can cause data loss or downtime if applied incorrectly to existing
  ### production environments. It is a ONE-WAY operation that cannot be rolled
  ### back without downtime. See the upgrade guide before enabling in production.

  skip_pg_for_brainstore_objects = "all"

  # Disable the quarantine VPC to simplify the sandbox deployment.
  # This disables user-defined function execution (scorers, tools) but avoids
  # ~30 dynamically-created Lambda functions that complicate teardown.
  # Set to true if you need to test user-defined functions.
  enable_quarantine_vpc = false

  ### Redis configuration
  # Reuse a subnet group in the data plane VPC; null creates one (default).
  # Changing the subnet group name on an existing deployment replaces Redis.
  # existing_elasticache_subnet_group_name = null
  redis_instance_type = "cache.t4g.small"
  redis_version       = "7.0"

  # Opt in to quarantine → module-managed Gateway PrivateLink. Default false.
  # Creating the path requires enable_quarantine_vpc; VPCs
  # may each be managed or existing, with private subnets in matching AZs.
  # API ECS receives the URL. External EKS requires this flag to remain false.
  # An explicit quarantine_proxy_url wins without suppressing resource creation.
  # The global gateway origin skips this path; see the variable for exceptions.
  # use_private_gateway_quarantine_proxy = false
  # quarantine_proxy_url                 = null

  # Increase only after AWS raises the CloudFront origin response timeout quota
  # for your account. AWS may require one connection attempt at higher timeouts.
  # cloudfront_origin_read_timeout        = 600
  # cloudfront_origin_connection_attempts = 1

  # Minimum TLS protocol version CloudFront negotiates with viewers. Requires
  # custom_certificate_arn to be set (Terraform errors otherwise) and is
  # distribution-wide. Lower this (e.g. to "TLSv1.2_2021") only if you have clients
  # that cannot negotiate TLS 1.3.
  # cloudfront_minimum_protocol_version = "TLSv1.2_2021"

  # How to handle URL-security validation failures for externally supplied outbound HTTP URLs.
  # Allowed values: "off", "proxy", "warn", "reject". Leaving it unset uses the
  # application default of "warn". "reject" blocks private and reserved addresses.
  unsafe_url_request_mode = "reject"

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

  # Optional custom CA bundle for outbound HTTPS from API ECS, Brainstore EC2, and Gateway ECS.
  # custom_ca_bundle_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-custom-ca-AbCdEf"

  # Non-secret env only. Put Secrets Manager ARNs in *_extra_secrets.
  # ai_gateway_extra_secrets = [
  #   {
  #     name      = "NATIVE_INFERENCE_SECRET_KEY"
  #     valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:native-inference-AbCdEf"
  #   }
  # ]

  ### Network configuration
  # Defaults are fine for most sandbox deployments. Only change if you need to
  # peer with other VPCs and the default CIDRs conflict.
  # vpc_cidr            = "10.175.0.0/21"
  # quarantine_vpc_cidr = "10.175.8.0/21"

  # SSM endpoints are created when enable_brainstore_ec2_ssm is true.
  # Set false only when SSM connectivity is provided separately.
  # create_ssm_vpc_endpoints = true

  # Secrets Manager endpoint is enabled by default in a module-managed main VPC.
  # Adds interface endpoint charges; Private DNS redirects regional API calls.
  # create_secrets_manager_vpc_endpoint = false # Opt out.

  ### S3 Block Public Access
  # New deployments only: skip bucket Block Public Access configuration when
  # customer controls own protection. Do not change this on an existing stack.
  # manage_s3_public_access_block = false

  ### S3 CORS configuration
  # Additional CORS origins for the code bundle and lambda responses buckets.
  # Use s3_additional_allowed_origins to apply the same origins to both buckets,
  # or set per-bucket vars to scope an origin to just one bucket. Values from all
  # three are merged. Supports wildcards in the domain name.
  # s3_additional_allowed_origins                  = ["https://app.example.com"]
  # s3_code_bundle_additional_allowed_origins      = []
  # s3_lambda_responses_additional_allowed_origins = []

  # Opt-in: VPC Flow Logs for module-created VPCs. Leave unset to disable.
  # A customer-provided S3 destination must already allow
  # delivery.logs.amazonaws.com. See the module README "VPC Flow Logs" section.
  # main_vpc_flow_log = {
  #   enabled = true
  # }
  # quarantine_vpc_flow_log = {
  #   enabled = true
  # }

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

  # Optional: freeze the KMS key. Turn it on in an apply after the one that creates the key, and
  # after the v8 upgrade on an existing stack. See MIGRATION_V8.md.
  # enable_kms_key_freeze = true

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
}
