# tflint-ignore-file: terraform_module_pinned_source

# Example configuration for Braintrust data plane deployment using external EKS
# with Quarantine VPC enabled and EKS Pod Identity.
#
# This configuration:
# - Uses external EKS deployment mode (use_deployment_mode_external_eks = true)
# - Enables EKS Pod Identity (enable_eks_pod_identity = true)
# - Deploys the Quarantine VPC (enable_quarantine_vpc = true)
# - Deploys all IAM permissions needed for the Quarantine VPC

module "braintrust-data-plane" {
  # Optional existing bootstrap-owned SSM/ECS transcript destination.
  # Does not enable sessions by itself. See docs/diagnostics-transcripts.md.
  # diagnostics_transcript_log_group_name = "/braintrust-byoc/example/diagnostics"
  # Using local source for testing - change to GitHub source for production
  source = "../../"
  # source = "github.com/braintrustdata/terraform-braintrust-data-plane"
  # Append '?ref=<version_tag>' to lock to a specific version of the module.

  # This is primarily used for tagging and naming resources in your AWS account.
  # Do not change this after deployment. RDS and S3 resources can not be renamed.
  deployment_name = local.deployment_name

  # Braintrust org to allow by name. For multi-org or ID-only access, use "*"
  # and set primary_org_name for service-token management.
  braintrust_org_name = "test-org"

  # Required when braintrust_org_name is "*", or when it is unset/empty and allowed_org_ids is empty.
  primary_org_name = "test-org"

  # Optional comma-separated Braintrust Org ID allowlist (IDs, not org names).
  # Example: "00000000-0000-4000-8000-000000000001,00000000-0000-4000-8000-000000000002"
  # If braintrust_org_name is a specific name, include that org's ID here
  # for forward compatibility.
  allowed_org_ids = ""

  # Enable external EKS deployment mode
  # When true, disables lambdas, ec2, and ingress submodules.
  # It assumes an EKS deployment is being done outside of terraform.
  use_deployment_mode_external_eks = true
  # function_secret_keys and service_token_secret_keys
  # are ignored in this mode. Configure the keyring environment variables in Helm.
  # brainstore_automation_writer_min_capacity, brainstore_automation_writer_max_capacity,
  # brainstore_automation_writer_target_cpu_utilization, and
  # brainstore_automation_writer_target_memory_utilization apply only to module-managed EC2, not EKS.

  # Loop runtime is not supported with external EKS deployments.
  enable_voice_sessions = false
  enable_loop_runtime   = false
  # Sandbox Service also requires the module-managed Loop runtime.
  enable_sandbox_service = true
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

  # Enable EKS Pod Identity for the Braintrust IAM roles. The API role needs a
  # trust on external EKS, so keep this on the first apply.
  # After the EKS cluster exists, set existing_eks_cluster_arn and eks_namespace
  # below in a separate apply to limit the trust to your cluster and namespace.
  # IRSA needs the cluster to exist before the first plan.
  enable_eks_pod_identity = true
  #enable_eks_irsa = true
  existing_eks_cluster_arn = var.existing_eks_cluster_arn
  eks_namespace            = local.eks_namespace
  # Enable the Quarantine VPC to run user defined functions in an isolated environment
  enable_quarantine_vpc = true

  #database_authorized_security_groups = {
  #  "<your EKS cluster security group name>" = "<your EKS cluster security group ID>"
  #}
  #redis_authorized_security_groups = {
  #   "<your EKS cluster security group name>" = "<your EKS cluster security group ID>"
  # }

  # CIDR block for the Quarantined VPC
  # You might need to adjust this so it does not conflict with any other VPC CIDR blocks
  # quarantine_vpc_cidr = "10.175.8.0/21"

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
  # postgres_multi_az = false

  # Daily window (UTC) during which automated RDS backups are created. Format: hh24:mi-hh24:mi.
  # postgres_backup_window = "00:00-00:30"

  # Weekly window (UTC) during which RDS system maintenance can occur. Format: ddd:hh24:mi-ddd:hh24:mi.
  # Default is Mon 08:00-11:00 UTC (12am-3am PST).
  # postgres_maintenance_window = "Mon:08:00-Mon:11:00"

  ### Redis configuration
  # Reuse a subnet group in the data plane VPC; null creates one (default).
  # Changing the subnet group name on an existing deployment replaces Redis.
  # existing_elasticache_subnet_group_name = null
  # Default is acceptable for typical production deployments.
  redis_instance_type = "cache.r7g.large"

  # Redis engine version
  redis_version = "7.0"

  # External EKS requires this flag to remain false. Helm owns the Gateway
  # and proxy URL wiring; Terraform does not create this PrivateLink path.
  # use_private_gateway_quarantine_proxy = false

  # unsafe_url_request_mode has no effect in external EKS mode, because Helm
  # runs the API and Gateway. Set api.unsafeUrlRequestMode = "reject" in your
  # Helm values instead.

  ### Network configuration
  # WARNING: You should choose these values carefully after discussing with your networking team.
  # Changing them after the fact is not possible and will require a complete rebuild of your Braintrust deployment.

  # CIDR block for the VPC. The core Braintrust services will be deployed in this VPC.
  # You might need to adjust this so it does not conflict with any other VPC CIDR blocks you intend to peer with Braintrust.
  # vpc_cidr = "10.175.0.0/21"

  # SSM endpoints are created when enable_brainstore_ec2_ssm is true.
  # Set false only when SSM connectivity is provided separately.
  # create_ssm_vpc_endpoints = true

  # Secrets Manager endpoint is enabled by default in a module-managed main VPC.
  # Adds interface endpoint charges; Private DNS redirects regional API calls.
  # create_secrets_manager_vpc_endpoint = false # Opt out.

  ### Tagging
  # Optionally add any custom AWS tags you want to apply to all resources created by the module
  # custom_tags = {
  #   CustomTagKey = "SomeValue"
  # }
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
  # Ignored in external EKS mode, where Helm owns the gateway.
  # ai_gateway_bedrock_assume_role_arns = ["arn:aws:iam::123456789012:role/braintrust-bedrock-role"]

  # Opt-in: restrict S3 VPC gateway endpoint (org and account lists compose; empty = unrestricted).
  # Current account is always allowed. When restricted, ECR starport + CloudWatch agent GetObject
  # exceptions are added automatically. Applies to any module-managed S3 VPC endpoint
  # (main and/or quarantine); does not modify customer-managed existing_* VPC endpoints.
  # s3_vpc_endpoint_resource_org_ids     = ["o-xxxxxxxxxx"]
  # s3_vpc_endpoint_resource_account_ids = ["123456789012"]
}

locals {
  deployment_name    = "braintrust"
  eks_cluster_name   = var.existing_eks_cluster_arn == null ? null : split("/", var.existing_eks_cluster_arn)[1]
  eks_cluster_region = var.existing_eks_cluster_arn == null ? null : split(":", var.existing_eks_cluster_arn)[3]
  eks_namespace      = var.existing_eks_cluster_arn == null ? var.eks_namespace : coalesce(var.eks_namespace, "braintrust")
}

data "aws_eks_cluster" "gateway_signing" {
  count  = var.existing_eks_cluster_arn == null ? 0 : 1
  name   = local.eks_cluster_name
  region = local.eks_cluster_region

  lifecycle {
    postcondition {
      condition     = self.arn == var.existing_eks_cluster_arn
      error_message = "The AWS provider must resolve existing_eks_cluster_arn in the configured account."
    }
  }
}

module "eks_gateway_signing" {
  source = "../../modules/eks-gateway-signing"
  count  = var.existing_eks_cluster_arn == null ? 0 : 1

  providers = {
    aws        = aws
    kubernetes = kubernetes.gateway_signing
  }

  deployment_name = local.deployment_name
  eks_cluster_arn = data.aws_eks_cluster.gateway_signing[0].arn
  namespace       = local.eks_namespace
}
