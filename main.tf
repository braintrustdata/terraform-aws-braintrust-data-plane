module "kms" {
  source = "./modules/kms"
  count  = var.kms_key_arn == "" ? 1 : 0

  deployment_name         = var.deployment_name
  additional_key_policies = var.additional_kms_key_policies
  custom_tags             = local.all_custom_tags
}

locals {
  # AWS Partner Network (APN) resource tag identifying Braintrust as the partner
  # for every resource this module deploys. This lets AWS provide and route
  # support and billing questions related to the deployment. It is applied to
  # all resources — including EC2 instances launched from the Brainstore ASGs,
  # which flow it through custom_tags -> common_tags with propagate_at_launch.
  # Merged after var.custom_tags so the partner identifier always wins and
  # cannot be accidentally overridden by a caller-supplied tag of the same key.
  apn_partner_tags = {
    "aws-apn-id" = "pc:8ebp76p17b7i08cjqrxaoj0y8"
  }
  all_custom_tags = merge(var.custom_tags, local.apn_partner_tags)

  kms_key_arn = var.kms_key_arn != "" ? var.kms_key_arn : module.kms[0].key_arn
  bastion_security_group = var.enable_braintrust_support_shell_access ? {
    "Remote Support Bastion" = module.remote_support[0].remote_support_security_group_id
  } : {}
  instance_connect_endpoint_security_group = var.enable_braintrust_support_shell_access ? {
    "EC2 Instance Connect Endpoint" = module.remote_support[0].instance_connect_endpoint_security_group_id
  } : {}

  # VPC configuration - handle both created and existing VPCs
  main_vpc_id                  = var.create_vpc ? module.main_vpc[0].vpc_id : var.existing_vpc_id
  main_vpc_private_subnet_1_id = var.create_vpc ? module.main_vpc[0].private_subnet_1_id : var.existing_private_subnet_1_id
  main_vpc_private_subnet_2_id = var.create_vpc ? module.main_vpc[0].private_subnet_2_id : var.existing_private_subnet_2_id
  main_vpc_private_subnet_3_id = var.create_vpc ? module.main_vpc[0].private_subnet_3_id : var.existing_private_subnet_3_id
  main_vpc_public_subnet_1_id  = var.create_vpc ? module.main_vpc[0].public_subnet_1_id : var.existing_public_subnet_1_id

  # Quarantine VPC configuration - handle both created and existing VPCs
  create_quarantine_vpc              = var.enable_quarantine_vpc && var.existing_quarantine_vpc_id == null
  quarantine_vpc_id                  = var.enable_quarantine_vpc ? (var.existing_quarantine_vpc_id != null ? var.existing_quarantine_vpc_id : module.quarantine_vpc[0].vpc_id) : null
  quarantine_vpc_private_subnet_1_id = var.enable_quarantine_vpc ? (var.existing_quarantine_vpc_id != null ? var.existing_quarantine_private_subnet_1_id : module.quarantine_vpc[0].private_subnet_1_id) : null
  quarantine_vpc_private_subnet_2_id = var.enable_quarantine_vpc ? (var.existing_quarantine_vpc_id != null ? var.existing_quarantine_private_subnet_2_id : module.quarantine_vpc[0].private_subnet_2_id) : null
  quarantine_vpc_private_subnet_3_id = var.enable_quarantine_vpc ? (var.existing_quarantine_vpc_id != null ? var.existing_quarantine_private_subnet_3_id : module.quarantine_vpc[0].private_subnet_3_id) : null
  quarantine_vpc_private_subnet_ids = var.enable_quarantine_vpc ? [
    local.quarantine_vpc_private_subnet_1_id,
    local.quarantine_vpc_private_subnet_2_id,
    local.quarantine_vpc_private_subnet_3_id,
  ] : []

  # Database subnet configuration - use custom subnets if provided, otherwise use main VPC private subnets
  database_subnet_ids = var.database_subnet_ids != null ? var.database_subnet_ids : [
    local.main_vpc_private_subnet_1_id,
    local.main_vpc_private_subnet_2_id,
    local.main_vpc_private_subnet_3_id
  ]
  # Object presence remains plan-known even when its fields reference resources
  # whose values will not be known until apply.
  use_postgres_connection_override = var.postgres_connection_override != null
  postgres_credentials_secret_arn = coalesce(
    try(var.postgres_connection_override.credentials_secret_arn, null),
    module.database.postgres_database_secret_arn,
  )
  postgres_credentials = jsondecode(data.aws_secretsmanager_secret_version.postgres_credentials.secret_string)
  postgres_username    = local.postgres_credentials.username
  postgres_password    = local.postgres_credentials.password
  postgres_host = coalesce(
    try(var.postgres_connection_override.host, null),
    module.database.postgres_database_address,
  )
  database_url_override_suffix = substr(sha1(join("|", [
    try(coalesce(var.postgres_connection_override.host, ""), ""),
    try(coalesce(var.postgres_connection_override.credentials_secret_arn, ""), ""),
  ])), 0, 8)
  database_url_secret_arn = (
    local.use_postgres_connection_override
    ? aws_secretsmanager_secret.database_url_override[0].arn
    : module.database.postgres_database_url_secret_arn
  )

  create_ecs_api                = !var.use_deployment_mode_external_eks
  enable_ecs_api                = local.create_ecs_api && var.enable_ecs_api
  create_ai_gateway             = var.create_ai_gateway && !var.use_deployment_mode_external_eks
  enable_ai_gateway             = local.create_ai_gateway && var.enable_ai_gateway
  create_brainstore_ec2         = !var.use_deployment_mode_external_eks
  enable_internal_observability = trimspace(nonsensitive(var.internal_observability_api_key)) != ""
  # Secret is shared by API ECS, gateway ECS, and Brainstore EC2 (Datadog agent).
  create_internal_observability_secret = local.enable_internal_observability && (
    local.create_ecs_api || local.create_ai_gateway || local.create_brainstore_ec2
  )
  use_existing_brainstore_license_secret = var.existing_brainstore_license_key_secret != null
  brainstore_license_key_kms_key_arn     = !var.use_deployment_mode_external_eks && local.use_existing_brainstore_license_secret ? var.existing_brainstore_license_key_secret.kms_key_arn : null
  create_brainstore_license_secret       = !var.use_deployment_mode_external_eks && !local.use_existing_brainstore_license_secret
  brainstore_license_key_secret_arn = !var.use_deployment_mode_external_eks ? (
    local.use_existing_brainstore_license_secret ? var.existing_brainstore_license_key_secret.arn : aws_secretsmanager_secret.brainstore_license_key[0].arn
  ) : ""
  brainstore_license_key_secret_version = !var.use_deployment_mode_external_eks ? (
    local.use_existing_brainstore_license_secret ? one([
      for version in data.aws_secretsmanager_secret_versions.brainstore_license_key[0].versions : version.version_id
      if contains(version.version_stages, "AWSCURRENT")
    ]) : aws_secretsmanager_secret_version.brainstore_license_key[0].version_id
  ) : ""
  internal_observability_api_key_secret_arn     = local.create_internal_observability_secret ? aws_secretsmanager_secret.internal_observability_api_key[0].arn : ""
  internal_observability_api_key_secret_version = local.create_internal_observability_secret ? aws_secretsmanager_secret_version.internal_observability_api_key[0].version_id : ""

  create_ingress                             = !var.use_deployment_mode_external_eks && !var.enable_private_dataplane
  api_url                                    = var.enable_private_dataplane ? (var.braintrust_api_alb_custom_domain == null ? null : "https://${var.braintrust_api_alb_custom_domain}") : (local.create_ingress ? module.ingress[0].api_url : null)
  voice_session_ws_base_url                  = var.enable_voice_sessions ? replace(var.custom_domain != null ? "https://${var.custom_domain}" : local.api_url, "https://", "wss://") : null
  internal_api_url                           = local.create_ecs_api ? (var.enable_private_dataplane ? module.api_ecs[0].internal_url : module.api_ecs[0].http_url) : null
  ai_proxy_url_ssm_parameter_name            = "/braintrust/${var.deployment_name}/ai-proxy-url"
  api_ecs_url_ssm_parameter_name             = "/braintrust/${var.deployment_name}/ecs-api-url"
  brainstore_ai_proxy_url_ssm_parameter_name = local.enable_ecs_api ? local.api_ecs_url_ssm_parameter_name : local.ai_proxy_url_ssm_parameter_name

  # SSM parameter selector passed to Brainstore. ECS mode pins to a specific
  # version ("<name>:<version>") so a URL change (e.g. HTTP -> HTTPS) bumps the
  # version, changes the launch template, and triggers a rolling instance
  # refresh. Lambda mode passes just the bare name.
  # Index the instance to avoid the module-wide dependency from a splat, which
  # cycles through API services waiting on Brainstore. ECS-enabled implies count = 1.
  brainstore_ai_proxy_url_ssm_parameter = (
    local.enable_ecs_api
    ? "${local.brainstore_ai_proxy_url_ssm_parameter_name}:${module.api_ecs[0].url_ssm_parameter_version}"
    : local.brainstore_ai_proxy_url_ssm_parameter_name
  )

  # AI Proxy Lambda Function URL. Null on external EKS and when enable_ecs_api
  # removes the function. Quarantine falls back to this only while it exists.
  # one() keeps this index-safe when services is absent.
  self_hosted_ai_proxy_url = one(module.services[*].ai_proxy_url)

  # Public mode retains its existing gateway path. Private mode uses one API endpoint.
  wire_quarantine_to_private_gateway = (
    !var.enable_private_dataplane &&
    var.use_private_gateway_quarantine_proxy &&
    local.create_ai_gateway &&
    !var.use_global_ai_gateway_origin
  )
  create_private_quarantine_api_access = var.enable_private_dataplane && var.create_quarantine_api_access
  quarantine_api_url                   = local.create_private_quarantine_api_access ? "http://${aws_vpc_endpoint.quarantine_gateway[0].dns_entry[0].dns_name}" : null
  quarantine_gateway_privatelink_proxy_url = try(
    "http://${aws_vpc_endpoint.quarantine_gateway[0].dns_entry[0].dns_name}/v1/proxy",
    null
  )
  # Whitespace-only is unset. API ECS trims the same way; a raw "   " would
  # pass a null check and then be omitted, which brings back the localhost fallback.
  quarantine_proxy_url_override = (
    var.quarantine_proxy_url == null ? null : (
      trimspace(var.quarantine_proxy_url) != "" ? trimspace(var.quarantine_proxy_url) : null
    )
  )
  # Distribution hostname (https://*.cloudfront.net), not a custom alias.
  # Same value Loop uses. Append /v1/proxy so getRuntimeEnv does not rewrite
  # it to /v1. Terraform records this ingress reference in both flag states,
  # so the API task definition waits on the CloudFront domain in Lambda mode
  # too. The domain does not depend on that task definition.
  cloudfront_quarantine_proxy_url = (
    local.enable_ecs_api && local.create_ingress ? "${trimsuffix(module.ingress[0].api_url, "/")}/v1/proxy" : null
  )
  api_ecs_quarantine_proxy_url = (
    var.enable_private_dataplane ? (local.create_private_quarantine_api_access ? "${local.quarantine_api_url}/v1/proxy" : null) : (
      local.quarantine_proxy_url_override != null ? local.quarantine_proxy_url_override : (
        local.quarantine_gateway_privatelink_proxy_url != null
        ? local.quarantine_gateway_privatelink_proxy_url
        : (
          local.self_hosted_ai_proxy_url != null
          ? local.self_hosted_ai_proxy_url
          : local.cloudfront_quarantine_proxy_url
        )
      )
    )
  )
  gateway_env_vars = local.enable_ai_gateway ? {
    GATEWAY_URL = module.gateway_ecs[0].gateway_url
  } : {}

  # Loop requires API ECS and Brainstore. Public mode routes CloudFront traffic
  # directly to Loop. Private mode routes the API ALB directly to Loop tasks.
  create_loop_runtime = local.create_ecs_api && var.enable_loop_runtime
  loop_runtime_authorized_security_groups = local.create_loop_runtime ? {
    "Loop Runtime" = module.loop_runtime_ecs[0].task_security_group_id
  } : {}

  loop_runtime_version = (
    var.loop_runtime_version_override != null
    ? var.loop_runtime_version_override
    : jsondecode(file("${path.module}/modules/loop-runtime-ecs/VERSIONS.json"))["loop-runtime"]
  )

  loop_runtime_brainstore_reader_url = local.create_loop_runtime ? format(
    "http://%s:%s",
    var.brainstore_fast_reader_instance_count > 0 ? module.brainstore[0].fast_reader_dns_name : module.brainstore[0].dns_name,
    module.brainstore[0].port,
  ) : ""

  # Loop uses the private gateway after cutover. Otherwise, it uses the hosted
  # gateway or the CloudFront API proxy. Gateway ingress exists before cutover.
  hosted_ai_gateway_proxy_url = format(
    "https://%s/v1/proxy",
    trimsuffix(replace(var.global_ai_gateway_origin_domain, "/^https?:\\/\\//", ""), "/"),
  )
  loop_runtime_ai_proxy_url = (
    local.enable_ai_gateway
    ? "${module.gateway_ecs[0].gateway_url}/v1/proxy"
    : (
      var.use_global_ai_gateway_origin
      ? local.hosted_ai_gateway_proxy_url
      : local.api_url
    )
  )

  # Only wire per-deployment backend URLs into Lambdas that call them. Do not
  # merge GATEWAY_URL into MigrateDatabaseFunction or crons — that changes their
  # env hash and re-runs migrations or replaces unrelated functions.
  # AutomationCron gets LOOP_RUNTIME_URL only (not GATEWAY_URL): ECS disables
  # in-process automation cron, so windowed Loop automations run in that Lambda.
  lambda_env_services              = toset(["APIHandler", "AIProxy"])
  loop_runtime_lambda_env_services = toset(["AutomationCron"])
  loop_runtime_lambda_env_vars = local.create_loop_runtime ? {
    LOOP_RUNTIME_URL = module.loop_runtime_alb[0].loop_runtime_url
  } : {}
  main_vpc_private_subnet_ids = [
    local.main_vpc_private_subnet_1_id,
    local.main_vpc_private_subnet_2_id,
    local.main_vpc_private_subnet_3_id,
  ]

  # Optional caller-provided attachment bucket. The module never creates, owns,
  # or modifies the bucket; it only derives the name for the ATTACHMENT_BUCKET
  # env var and grants the API roles access. Null when the feature is disabled.
  attachment_s3_bucket_arn         = var.existing_attachment_s3_bucket_arn
  attachment_s3_bucket_kms_key_arn = var.existing_attachment_s3_bucket_kms_key_arn
  attachment_s3_bucket_name        = var.existing_attachment_s3_bucket_arn != null ? split(":::", var.existing_attachment_s3_bucket_arn)[1] : null
  enable_private_ai_gateway_origin = local.create_ai_gateway && var.use_private_ai_gateway_origin && !var.enable_private_dataplane
  service_extra_env_vars = merge(
    var.service_extra_env_vars,
    { for svc in local.lambda_env_services : svc => merge(
      lookup(var.service_extra_env_vars, svc, {}),
      local.loop_runtime_lambda_env_vars,
    ) },
    { for svc in local.loop_runtime_lambda_env_services : svc => merge(
      lookup(var.service_extra_env_vars, svc, {}),
      local.loop_runtime_lambda_env_vars,
    ) },
  )

  # Wire the data-plane KMS key into module-managed Flow Log destinations unless
  # the caller passed their own CMK. Avoids a cycle (cannot use this module's
  # kms_key_arn output as an input to the same module).
  main_vpc_flow_log = merge(var.main_vpc_flow_log, {
    kms_key_arn = coalesce(var.main_vpc_flow_log.kms_key_arn, local.kms_key_arn)
  })
  quarantine_vpc_flow_log = merge(var.quarantine_vpc_flow_log, {
    kms_key_arn = coalesce(var.quarantine_vpc_flow_log.kms_key_arn, local.kms_key_arn)
  })
}

module "main_vpc" {
  source = "./modules/vpc"
  count  = var.create_vpc ? 1 : 0

  deployment_name = var.deployment_name
  vpc_name        = "main"
  vpc_cidr        = var.vpc_cidr

  public_subnet_1_cidr                 = cidrsubnet(var.vpc_cidr, 3, 0)
  public_subnet_1_az                   = local.public_subnet_1_az
  private_subnet_1_cidr                = cidrsubnet(var.vpc_cidr, 3, 1)
  private_subnet_1_az                  = local.private_subnet_1_az
  private_subnet_2_cidr                = cidrsubnet(var.vpc_cidr, 3, 2)
  private_subnet_2_az                  = local.private_subnet_2_az
  private_subnet_3_cidr                = cidrsubnet(var.vpc_cidr, 3, 3)
  private_subnet_3_az                  = local.private_subnet_3_az
  create_secrets_manager_vpc_endpoint  = var.create_secrets_manager_vpc_endpoint
  create_ssm_vpc_endpoints             = var.create_ssm_vpc_endpoints
  enable_brainstore_ec2_ssm            = var.enable_brainstore_ec2_ssm
  s3_vpc_endpoint_resource_org_ids     = var.s3_vpc_endpoint_resource_org_ids
  s3_vpc_endpoint_resource_account_ids = var.s3_vpc_endpoint_resource_account_ids
  custom_tags                          = local.all_custom_tags
  permissions_boundary_arn             = var.permissions_boundary_arn
  flow_log                             = local.main_vpc_flow_log
  manage_s3_public_access_block        = var.manage_s3_public_access_block
}

module "quarantine_vpc" {
  source = "./modules/vpc"
  count  = local.create_quarantine_vpc ? 1 : 0

  deployment_name = var.deployment_name
  vpc_name        = "quarantine"
  vpc_cidr        = var.quarantine_vpc_cidr

  public_subnet_1_cidr                 = cidrsubnet(var.quarantine_vpc_cidr, 3, 0)
  public_subnet_1_az                   = local.quarantine_public_subnet_1_az
  private_subnet_1_cidr                = cidrsubnet(var.quarantine_vpc_cidr, 3, 1)
  private_subnet_1_az                  = local.quarantine_private_subnet_1_az
  private_subnet_2_cidr                = cidrsubnet(var.quarantine_vpc_cidr, 3, 2)
  private_subnet_2_az                  = local.quarantine_private_subnet_2_az
  private_subnet_3_cidr                = cidrsubnet(var.quarantine_vpc_cidr, 3, 3)
  private_subnet_3_az                  = local.quarantine_private_subnet_3_az
  s3_vpc_endpoint_resource_org_ids     = var.s3_vpc_endpoint_resource_org_ids
  s3_vpc_endpoint_resource_account_ids = var.s3_vpc_endpoint_resource_account_ids
  custom_tags                          = local.all_custom_tags
  permissions_boundary_arn             = var.permissions_boundary_arn
  flow_log                             = local.quarantine_vpc_flow_log
  manage_s3_public_access_block        = var.manage_s3_public_access_block
}

module "database" {
  source                              = "./modules/database"
  deployment_name                     = var.deployment_name
  postgres_instance_type              = var.postgres_instance_type
  multi_az                            = var.postgres_multi_az
  postgres_storage_size               = var.postgres_storage_size
  postgres_max_storage_size           = var.postgres_max_storage_size
  postgres_storage_type               = var.postgres_storage_type
  postgres_version                    = var.postgres_version
  postgres_parameters                 = var.postgres_parameters
  database_subnet_ids                 = local.database_subnet_ids
  existing_database_subnet_group_name = var.existing_database_subnet_group_name
  vpc_id                              = local.main_vpc_id
  authorized_security_groups = merge(
    merge(
      {
        "API"        = module.services_common.api_security_group_id
        "Brainstore" = module.services_common.brainstore_instance_security_group_id
      },
      var.database_authorized_security_groups,
      # This is a deprecated security group that will be removed in the future
      !var.use_deployment_mode_external_eks ? { "Lambda Services" = module.services[0].lambda_security_group_id } : {}
    ),
    local.bastion_security_group,
  )
  loop_runtime_security_groups       = local.loop_runtime_authorized_security_groups
  postgres_storage_iops              = var.postgres_storage_iops
  postgres_storage_throughput        = var.postgres_storage_throughput
  auto_minor_version_upgrade         = var.postgres_auto_minor_version_upgrade
  backup_retention_period            = var.postgres_backup_retention_period
  backup_window                      = var.postgres_backup_window
  apply_immediately                  = var.postgres_apply_immediately
  maintenance_window                 = var.postgres_maintenance_window
  DANGER_disable_deletion_protection = var.DANGER_disable_database_deletion_protection

  kms_key_arn              = local.kms_key_arn
  permissions_boundary_arn = var.permissions_boundary_arn
  custom_tags              = local.all_custom_tags
}

module "redis" {
  source = "./modules/elasticache"

  deployment_name = var.deployment_name
  subnet_ids = [
    local.main_vpc_private_subnet_1_id,
    local.main_vpc_private_subnet_2_id,
    local.main_vpc_private_subnet_3_id
  ]
  vpc_id                                 = local.main_vpc_id
  kms_key_arn                            = local.kms_key_arn
  existing_elasticache_subnet_group_name = var.existing_elasticache_subnet_group_name
  authorized_security_groups = merge(
    merge(
      {
        "API"        = module.services_common.api_security_group_id
        "Brainstore" = module.services_common.brainstore_instance_security_group_id
      },
      var.redis_authorized_security_groups,
      # This is a deprecated security group that will be removed in the future
      !var.use_deployment_mode_external_eks ? { "Lambda Services" = module.services[0].lambda_security_group_id } : {}
    ),
    local.bastion_security_group,
  )
  loop_runtime_security_groups = local.loop_runtime_authorized_security_groups
  use_redis_replication_group  = var.use_redis_replication_group
  redis_instance_type          = var.redis_instance_type
  redis_version                = var.redis_version
  apply_immediately            = var.redis_apply_immediately
  custom_tags                  = local.all_custom_tags
}

module "storage" {
  source = "./modules/storage"

  deployment_name                                = var.deployment_name
  kms_key_arn                                    = local.kms_key_arn
  create_brainstore_s3_bucket                    = var.create_brainstore_s3_bucket
  existing_brainstore_s3_bucket_arn              = var.existing_brainstore_s3_bucket_arn
  brainstore_s3_bucket_retention_days            = var.brainstore_s3_bucket_retention_days
  s3_additional_allowed_origins                  = var.s3_additional_allowed_origins
  s3_code_bundle_additional_allowed_origins      = var.s3_code_bundle_additional_allowed_origins
  s3_lambda_responses_additional_allowed_origins = var.s3_lambda_responses_additional_allowed_origins
  enable_s3_bucket_abac                          = var.enable_s3_bucket_abac
  manage_s3_public_access_block                  = var.manage_s3_public_access_block
  s3_server_access_logging                       = var.s3_server_access_logging
  custom_tags                                    = local.all_custom_tags
}

locals {
  create_brainstore_s3_express_bucket     = var.brainstore_s3_express_zone_id != null
  create_loop_runtime_marker_access_point = local.create_brainstore_s3_express_bucket && local.create_loop_runtime
}

resource "aws_s3_directory_bucket" "brainstore_s3_express" {
  count  = local.create_brainstore_s3_express_bucket ? 1 : 0
  bucket = "${var.deployment_name}-brainstore-${data.aws_caller_identity.current.account_id}--${var.brainstore_s3_express_zone_id}--x-s3"
  tags   = merge(local.all_custom_tags, { BraintrustDeploymentName = var.deployment_name })

  location {
    name = var.brainstore_s3_express_zone_id
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "brainstore_active_write_markers" {
  count  = local.create_brainstore_s3_express_bucket ? 1 : 0
  bucket = aws_s3_directory_bucket.brainstore_s3_express[0].bucket

  rule {
    id     = "expire-abandoned-markers"
    status = "Enabled"
    filter {
      prefix = "${var.brainstore_s3_express_realtime_wal_prefix}/active-writes/"
    }
    expiration {
      days = 1
    }
  }

  depends_on = [aws_s3_bucket_policy.brainstore_s3_express]
}

resource "aws_vpc_endpoint" "brainstore_s3_express" {
  count             = local.create_brainstore_s3_express_bucket ? 1 : 0
  vpc_id            = local.main_vpc_id
  service_name      = "com.amazonaws.${data.aws_region.s3_express[0].region}.s3express"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = var.create_vpc ? [module.main_vpc[0].private_route_table_id] : var.brainstore_s3_express_route_table_ids
  tags              = merge(local.all_custom_tags, { BraintrustDeploymentName = var.deployment_name })
}

resource "aws_iam_role_policy" "brainstore_s3_express" {
  for_each = local.create_brainstore_s3_express_bucket ? toset(["api", "brainstore"]) : toset([])
  name     = "BrainstoreS3Express"
  role     = each.key == "api" ? module.services_common.api_handler_role_name : module.services_common.brainstore_iam_role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3express:CreateSession"
      Resource = aws_s3_directory_bucket.brainstore_s3_express[0].arn
    }]
  })
}

resource "aws_s3_access_point" "loop_runtime_active_write_markers" {
  count  = local.create_loop_runtime_marker_access_point ? 1 : 0
  bucket = aws_s3_directory_bucket.brainstore_s3_express[0].bucket
  name   = "${var.deployment_name}-usage--${var.brainstore_s3_express_zone_id}--xa-s3"
  tags   = merge(local.all_custom_tags, { BraintrustDeploymentName = var.deployment_name })

  vpc_configuration {
    vpc_id = local.main_vpc_id
  }
}

resource "aws_s3control_directory_bucket_access_point_scope" "loop_runtime_active_write_markers" {
  count      = local.create_loop_runtime_marker_access_point ? 1 : 0
  account_id = data.aws_caller_identity.current.account_id
  name       = aws_s3_access_point.loop_runtime_active_write_markers[0].name

  scope {
    permissions = ["GetObject", "PutObject", "DeleteObject"]
    prefixes    = ["${var.brainstore_s3_express_realtime_wal_prefix}/active-writes/*/usage_events:*/*"]
  }
}

resource "aws_s3_bucket_policy" "brainstore_s3_express" {
  count  = local.create_brainstore_s3_express_bucket ? 1 : 0
  bucket = aws_s3_directory_bucket.brainstore_s3_express[0].bucket
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([{
      Effect    = "Allow"
      Principal = { Service = "lifecycle.s3.amazonaws.com" }
      Action    = "s3express:CreateSession"
      Resource  = aws_s3_directory_bucket.brainstore_s3_express[0].arn
      Condition = { StringEquals = { "s3express:SessionMode" = "ReadWrite" } }
      }], local.create_loop_runtime_marker_access_point ? [{
      Effect    = "Allow"
      Principal = { AWS = module.loop_runtime_ecs[0].task_role_arn }
      Action    = "s3express:CreateSession"
      Resource  = aws_s3_directory_bucket.brainstore_s3_express[0].arn
      Condition = {
        ArnEquals = { "s3express:DataAccessPointArn" = aws_s3_access_point.loop_runtime_active_write_markers[0].arn }
      }
    }] : [])
  })

  depends_on = [aws_s3control_directory_bucket_access_point_scope.loop_runtime_active_write_markers]
}

resource "aws_iam_role_policy" "loop_runtime_active_write_markers" {
  count = local.create_loop_runtime_marker_access_point ? 1 : 0
  name  = "LoopRuntimeActiveWriteMarkers"
  role  = module.loop_runtime_ecs[0].task_role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3express:CreateSession"
      Resource = aws_s3_access_point.loop_runtime_active_write_markers[0].arn
    }]
  })

  depends_on = [aws_s3control_directory_bucket_access_point_scope.loop_runtime_active_write_markers]
}

module "services" {
  source = "./modules/services"
  count  = !var.use_deployment_mode_external_eks ? 1 : 0

  brainstore_deployment_id = module.brainstore_deployment[0].completion_id
  gateway_url              = local.enable_ai_gateway ? module.gateway_ecs[0].gateway_url : null

  deployment_name             = var.deployment_name
  lambda_version_tag_override = local.lambda_version_tag
  enable_ecs_api              = local.enable_ecs_api

  # Telemetry
  monitoring_telemetry = var.monitoring_telemetry

  # Data stores
  postgres_username = local.postgres_username
  postgres_password = local.postgres_password
  postgres_host     = local.postgres_host
  postgres_port     = module.database.postgres_database_port

  use_redis_replication_group = var.use_redis_replication_group
  redis_auth_token            = module.redis.redis_auth_token
  redis_host                  = module.redis.redis_endpoint
  redis_port                  = module.redis.redis_port

  brainstore_enabled              = true
  brainstore_default              = var.brainstore_default
  brainstore_hostname             = module.brainstore[0].dns_name
  brainstore_writer_hostname      = var.brainstore_writer_instance_count > 0 ? module.brainstore[0].writer_dns_name : null
  brainstore_fast_reader_hostname = var.brainstore_fast_reader_instance_count > 0 ? module.brainstore[0].fast_reader_dns_name : null
  brainstore_s3_bucket_name       = module.storage.brainstore_bucket_id
  brainstore_port                 = module.brainstore[0].port
  brainstore_etl_batch_size       = var.brainstore_etl_batch_size
  brainstore_wal_footer_version   = var.brainstore_wal_footer_version
  skip_pg_for_brainstore_objects  = var.skip_pg_for_brainstore_objects

  brainstore_automation_writer_hostname = module.brainstore[0].automation_writer_dns_name

  # Storage
  code_bundle_bucket_arn      = module.storage.code_bundle_bucket_arn
  lambda_responses_bucket_arn = module.storage.lambda_responses_bucket_arn
  attachment_bucket_name      = local.attachment_s3_bucket_name

  # Service configuration
  braintrust_org_name                        = var.braintrust_org_name
  primary_org_name                           = var.primary_org_name
  allowed_org_ids                            = var.allowed_org_ids
  btql_audit_logs_strict_org_ids             = var.btql_audit_logs_strict_org_ids
  btql_audit_logs_best_effort_org_ids        = var.btql_audit_logs_best_effort_org_ids
  api_handler_provisioned_concurrency        = var.api_handler_provisioned_concurrency
  api_handler_reserved_concurrent_executions = var.api_handler_reserved_concurrent_executions
  api_handler_memory_limit                   = var.api_handler_memory_limit
  ai_proxy_reserved_concurrent_executions    = var.ai_proxy_reserved_concurrent_executions
  ai_proxy_memory_limit                      = var.ai_proxy_memory_limit
  whitelisted_origins                        = var.whitelisted_origins
  outbound_rate_limit_window_minutes         = var.outbound_rate_limit_window_minutes
  outbound_rate_limit_max_requests           = var.outbound_rate_limit_max_requests
  unsafe_url_request_mode                    = var.unsafe_url_request_mode
  url_security_dns_servers                   = var.url_security_dns_servers
  url_security_allow_cidrs                   = var.url_security_allow_cidrs
  extra_env_vars                             = local.service_extra_env_vars

  # Billing usage telemetry
  disable_billing_telemetry_aggregation = var.disable_billing_telemetry_aggregation
  billing_telemetry_log_level           = var.billing_telemetry_log_level

  # Networking
  vpc_id = local.main_vpc_id
  service_subnet_ids = [
    local.main_vpc_private_subnet_1_id,
    local.main_vpc_private_subnet_2_id,
    local.main_vpc_private_subnet_3_id
  ]

  # Quarantine VPC
  use_quarantine_vpc = var.enable_quarantine_vpc
  quarantine_vpc_id  = local.quarantine_vpc_id
  quarantine_vpc_private_subnets = var.enable_quarantine_vpc ? [
    local.quarantine_vpc_private_subnet_1_id,
    local.quarantine_vpc_private_subnet_2_id,
    local.quarantine_vpc_private_subnet_3_id
  ] : []
  enable_quarantine_pruner = var.enable_quarantine_pruner
  quarantine_pruner_mode   = var.quarantine_pruner_mode

  kms_key_arn                         = local.kms_key_arn
  permissions_boundary_arn            = var.permissions_boundary_arn
  api_handler_role_arn                = module.services_common.api_handler_role_arn
  api_security_group_id               = module.services_common.api_security_group_id
  function_tools_secret_key           = local.function_secret_key
  service_token_secret_key            = local.service_token_secret_key
  quarantine_invoke_role_arn          = module.services_common.quarantine_invoke_role_arn
  quarantine_function_role_arn        = module.services_common.quarantine_function_role_arn
  quarantine_lambda_security_group_id = module.services_common.quarantine_lambda_security_group_id
  custom_tags                         = local.all_custom_tags

  # Observability
  internal_observability_api_key                = var.internal_observability_api_key
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region
  internal_observability_trace_disabled_plugins = var.internal_observability_trace_disabled_plugins
}

module "ecs" {
  source = "./modules/ecs"
  count  = local.create_ai_gateway || local.create_ecs_api || local.create_loop_runtime ? 1 : 0

  deployment_name                       = var.deployment_name
  diagnostics_transcript_log_group_name = var.diagnostics_transcript_log_group_name
  kms_key_arn                           = local.kms_key_arn
  container_insights                    = var.container_insights
  custom_tags                           = local.all_custom_tags
}

module "gateway_alb" {
  source = "./modules/gateway-alb"
  count  = local.create_ai_gateway ? 1 : 0

  deployment_name                      = var.deployment_name
  vpc_id                               = local.main_vpc_id
  private_subnet_ids                   = local.main_vpc_private_subnet_ids
  enable_cloudfront_vpc_origin_ingress = local.enable_private_ai_gateway_origin
  authorized_security_groups = merge(
    {
      "API"        = module.services_common.api_security_group_id
      "Brainstore" = module.services_common.brainstore_instance_security_group_id
    },
    var.ai_gateway_authorized_security_groups,
  )
  loop_runtime_security_groups   = local.loop_runtime_authorized_security_groups
  alb_client_keep_alive          = var.ai_gateway_alb_client_keep_alive
  alb_idle_timeout               = var.ai_gateway_alb_idle_timeout
  alb_deregistration_delay       = var.ai_gateway_alb_deregistration_delay
  alb_drop_invalid_header_fields = var.ai_gateway_alb_drop_invalid_header_fields
  custom_tags                    = local.all_custom_tags
}

module "gateway_ecs" {
  source = "./modules/gateway-ecs"
  count  = local.create_ai_gateway ? 1 : 0

  deployment_name                       = var.deployment_name
  diagnostics_transcript_log_group_name = var.diagnostics_transcript_log_group_name
  kms_key_arn                           = local.kms_key_arn
  vpc_id                                = local.main_vpc_id
  private_subnet_ids                    = local.main_vpc_private_subnet_ids
  ecs_cluster_arn                       = module.ecs[0].cluster_arn
  ecs_cluster_name                      = module.ecs[0].cluster_name
  container_image = format(
    "public.ecr.aws/braintrust/gateway:%s",
    var.ai_gateway_version_override != null ? var.ai_gateway_version_override : jsondecode(file("${path.module}/modules/gateway-ecs/VERSIONS.json"))["gateway"]
  )
  cpu                         = var.ai_gateway_cpu
  memory                      = var.ai_gateway_memory
  cpu_architecture            = var.ai_gateway_cpu_architecture
  min_capacity                = var.ai_gateway_min_capacity
  max_capacity                = var.ai_gateway_max_capacity
  target_cpu_utilization      = var.ai_gateway_target_cpu_utilization
  target_memory_utilization   = var.ai_gateway_target_memory_utilization
  log_retention_days          = var.ai_gateway_log_retention_days
  permissions_boundary_arn    = var.permissions_boundary_arn
  redis_url_secret_arn        = module.redis.redis_url_secret_arn
  redis_url_secret_version_id = module.redis.redis_url_secret_version_id
  redis_port                  = module.redis.redis_port
  redis_security_group_id     = module.redis.redis_security_group_id
  target_group_arn            = module.gateway_alb[0].gateway_target_group_arn
  alb_security_group_id       = module.gateway_alb[0].gateway_alb_security_group_id
  gateway_http_listener_arn   = module.gateway_alb[0].gateway_http_listener_arn
  gateway_url                 = module.gateway_alb[0].gateway_url
  additional_target_group_arns = var.enable_private_dataplane ? {
    "API" = module.api_ecs[0].private_gateway_target_group_arn
  } : {}
  authorized_security_groups = var.enable_private_dataplane ? {
    "API" = module.api_ecs[0].alb_security_group_id
  } : {}
  extra_env_vars = merge(var.ai_gateway_extra_env_vars, var.enable_private_dataplane ? {
    OVERRIDE_BRAINTRUST_API_URL = local.internal_api_url
  } : {})
  extra_secrets                         = var.ai_gateway_extra_secrets
  custom_ca_bundle_secret_arn           = var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn          = var.custom_ca_bundle_kms_key_arn
  custom_tags                           = local.all_custom_tags
  brainstore_s3_bucket_arn              = module.storage.brainstore_bucket_arn
  brainstore_s3_bucket_kms_key_arn      = var.existing_brainstore_s3_bucket_kms_key_arn
  brainstore_license_key_secret_arn     = local.brainstore_license_key_secret_arn
  brainstore_license_key_secret_version = local.brainstore_license_key_secret_version
  brainstore_license_key_kms_key_arn    = local.brainstore_license_key_kms_key_arn
  enable_execute_command                = var.ai_gateway_enable_execute_command
  org_name                              = var.braintrust_org_name
  allowed_org_ids                       = var.allowed_org_ids
  usage_signing_key                     = var.ai_gateway_usage_signing_key
  braintrust_app_url                    = var.ai_gateway_braintrust_app_url
  braintrust_api_url                    = local.internal_api_url
  unsafe_url_request_mode               = var.unsafe_url_request_mode
  url_security_dns_servers              = var.url_security_dns_servers
  url_security_allow_cidrs              = var.url_security_allow_cidrs
  bedrock_assume_role_arns              = var.ai_gateway_bedrock_assume_role_arns

  # Observability
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_enabled                = local.create_internal_observability_secret
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region
  internal_observability_trace_disabled_plugins = var.internal_observability_trace_disabled_plugins
}

module "loop_runtime_alb" {
  source = "./modules/loop-runtime-alb"
  count  = local.create_loop_runtime ? 1 : 0

  deployment_name                      = var.deployment_name
  vpc_id                               = local.main_vpc_id
  private_subnet_ids                   = local.main_vpc_private_subnet_ids
  enable_cloudfront_vpc_origin_ingress = !var.enable_private_dataplane
  authorized_security_groups = {
    "API" = module.services_common.api_security_group_id
  }
  alb_deregistration_delay = var.loop_runtime_alb_deregistration_delay
  custom_tags              = local.all_custom_tags
}

module "loop_runtime_sandbox_aws_microvm" {
  source = "./modules/loop-runtime-sandbox-aws-microvm"
  count  = local.create_loop_runtime ? 1 : 0

  deployment_name          = var.deployment_name
  permissions_boundary_arn = var.permissions_boundary_arn
  microvm_version_tag      = local.loop_runtime_version

  endpoint_vpc_id           = local.main_vpc_id
  endpoint_subnet_ids       = local.main_vpc_private_subnet_ids
  runtime_security_group_id = module.loop_runtime_ecs[0].task_security_group_id

  microvm_minimum_memory_mib            = var.loop_runtime_microvm_minimum_memory_mib
  microvm_max_idle_duration_seconds     = var.loop_runtime_microvm_max_idle_duration_seconds
  microvm_suspended_duration_seconds    = var.loop_runtime_microvm_suspended_duration_seconds
  microvm_maximum_duration_seconds      = var.loop_runtime_microvm_maximum_duration_seconds
  microvm_auth_token_expiration_minutes = var.loop_runtime_microvm_auth_token_expiration_minutes
  enable_microvm_runtime_logs           = var.enable_loop_runtime_microvm_runtime_logs
  vpc_cidr                              = var.loop_runtime_sandbox_vpc_cidr
  existing_vpc_id                       = var.loop_runtime_sandbox_existing_vpc_id
  existing_private_subnet_1_id          = var.loop_runtime_sandbox_existing_private_subnet_1_id
  existing_private_subnet_2_id          = var.loop_runtime_sandbox_existing_private_subnet_2_id
  existing_private_subnet_3_id          = var.loop_runtime_sandbox_existing_private_subnet_3_id
  manage_existing_vpc_dns_firewall      = var.loop_runtime_sandbox_manage_existing_vpc_dns_firewall

  kms_key_arn = local.kms_key_arn
  custom_tags = local.all_custom_tags
}

module "loop_runtime_ecs" {
  source = "./modules/loop-runtime-ecs"
  count  = local.create_loop_runtime ? 1 : 0

  deployment_name                       = var.deployment_name
  diagnostics_transcript_log_group_name = var.diagnostics_transcript_log_group_name
  kms_key_arn                           = local.kms_key_arn
  vpc_id                                = local.main_vpc_id
  private_subnet_ids                    = local.main_vpc_private_subnet_ids
  ecs_cluster_arn                       = module.ecs[0].cluster_arn
  ecs_cluster_name                      = module.ecs[0].cluster_name

  container_image = format("public.ecr.aws/braintrust/loop-runtime:%s", local.loop_runtime_version)

  cpu                       = var.loop_runtime_task_cpu
  memory                    = var.loop_runtime_task_memory
  ephemeral_storage_gib     = var.loop_runtime_ephemeral_storage_gib
  min_capacity              = var.loop_runtime_min_capacity
  max_capacity              = var.loop_runtime_max_capacity
  target_cpu_utilization    = var.loop_runtime_target_cpu_utilization
  target_memory_utilization = var.loop_runtime_target_memory_utilization
  log_retention_days        = var.loop_runtime_log_retention_days
  permissions_boundary_arn  = var.permissions_boundary_arn
  enable_execute_command    = var.loop_runtime_enable_execute_command

  target_conversation_utilization = var.loop_runtime_target_conversation_utilization

  target_group_arn               = module.loop_runtime_alb[0].loop_runtime_target_group_arn
  alb_security_group_id          = module.loop_runtime_alb[0].loop_runtime_alb_security_group_id
  loop_runtime_http_listener_arn = module.loop_runtime_alb[0].loop_runtime_http_listener_arn
  additional_target_group_arns = var.enable_private_dataplane ? {
    "API" = module.api_ecs[0].private_loop_runtime_target_group_arn
  } : {}
  authorized_security_groups = var.enable_private_dataplane ? {
    "API" = module.api_ecs[0].alb_security_group_id
  } : {}

  sandbox_egress_gateway_target_group_arn = module.loop_runtime_sandbox_aws_microvm[0].egress_gateway_target_group_arn
  sandbox_egress_gateway_authorized_security_groups = {
    "Loop Sandbox Egress Gateway" = module.loop_runtime_sandbox_aws_microvm[0].egress_gateway_security_group_id
  }

  sandbox_env_vars                 = module.loop_runtime_sandbox_aws_microvm[0].sandbox_env_vars
  additional_task_role_policy_json = module.loop_runtime_sandbox_aws_microvm[0].task_role_policy_json

  database_url_secret_arn     = local.database_url_secret_arn
  redis_url_secret_arn        = module.redis.redis_url_secret_arn
  redis_url_secret_version_id = module.redis.redis_url_secret_version_id
  function_tools_secret_arn   = module.services_common.function_tools_secret_arn

  function_secret_keys_secret_arn = local.function_keyring_secret_arn
  service_token_secret_arn        = local.service_token_keyring_secret_arn

  brainstore_s3_bucket_name        = module.storage.brainstore_bucket_id
  brainstore_s3_bucket_arn         = module.storage.brainstore_bucket_arn
  brainstore_s3_bucket_kms_key_arn = var.existing_brainstore_s3_bucket_kms_key_arn
  code_bundle_bucket               = module.storage.code_bundle_bucket_id
  code_bundle_bucket_arn           = module.storage.code_bundle_bucket_arn

  brainstore_reader_url = local.loop_runtime_brainstore_reader_url
  ai_proxy_url          = local.loop_runtime_ai_proxy_url
  braintrust_api_url    = var.enable_private_dataplane ? local.internal_api_url : local.api_url

  brainstore_locks_s3_path       = var.brainstore_locks_s3_path
  brainstore_wal_footer_version  = var.brainstore_wal_footer_version
  skip_pg_for_brainstore_objects = var.skip_pg_for_brainstore_objects

  brainstore_license_key_secret_arn     = local.brainstore_license_key_secret_arn
  brainstore_license_key_secret_version = local.brainstore_license_key_secret_version
  brainstore_license_key_kms_key_arn    = local.brainstore_license_key_kms_key_arn
  monitoring_telemetry                  = var.monitoring_telemetry

  org_name        = var.braintrust_org_name
  allowed_org_ids = var.allowed_org_ids
  extra_env_vars = merge(var.loop_runtime_extra_env_vars, var.enable_private_dataplane ? {
    BRAINTRUST_API_URL        = local.internal_api_url
    LOOP_RUNTIME_AI_PROXY_URL = local.loop_runtime_ai_proxy_url
  } : {})

  internal_observability_enabled                = local.create_internal_observability_secret
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region

  custom_tags = local.all_custom_tags
}

module "api_ecs" {
  source = "./modules/api-ecs"
  count  = local.create_ecs_api ? 1 : 0

  brainstore_deployment_id = module.brainstore_deployment[0].completion_id
  database_migration_id    = module.services[0].database_migration_id

  deployment_name      = var.deployment_name
  api_version_override = local.api_version_tag

  enable_voice_sessions     = var.enable_voice_sessions
  voice_session_ws_base_url = local.voice_session_ws_base_url

  # Telemetry
  monitoring_telemetry                          = var.monitoring_telemetry
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_enabled                = local.create_internal_observability_secret
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region
  internal_observability_trace_disabled_plugins = var.internal_observability_trace_disabled_plugins

  # Data stores
  database_url_secret_arn      = local.database_url_secret_arn
  redis_url_secret_arn         = module.redis.redis_url_secret_arn
  redis_url_secret_version_id  = module.redis.redis_url_secret_version_id
  function_tools_secret_arn    = module.services_common.function_tools_secret_arn
  custom_ca_bundle_secret_arn  = var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn = var.custom_ca_bundle_kms_key_arn

  function_secret_keys_secret_arn = local.function_keyring_secret_arn
  service_token_secret_arn        = local.service_token_keyring_secret_arn

  # Brainstore
  brainstore_hostname                   = module.brainstore[0].dns_name
  brainstore_writer_hostname            = var.brainstore_writer_instance_count > 0 ? module.brainstore[0].writer_dns_name : null
  brainstore_fast_reader_hostname       = var.brainstore_fast_reader_instance_count > 0 ? module.brainstore[0].fast_reader_dns_name : null
  brainstore_s3_bucket_name             = module.storage.brainstore_bucket_id
  brainstore_port                       = module.brainstore[0].port
  brainstore_etl_batch_size             = var.brainstore_etl_batch_size
  brainstore_wal_footer_version         = var.brainstore_wal_footer_version
  skip_pg_for_brainstore_objects        = var.skip_pg_for_brainstore_objects
  brainstore_license_key_secret_arn     = local.brainstore_license_key_secret_arn
  brainstore_license_key_secret_version = local.brainstore_license_key_secret_version
  brainstore_license_key_kms_key_arn    = local.brainstore_license_key_kms_key_arn

  brainstore_automation_writer_hostname = module.brainstore[0].automation_writer_dns_name

  # Storage
  code_bundle_bucket     = module.storage.code_bundle_bucket_id
  response_bucket        = module.storage.lambda_responses_bucket_id
  attachment_bucket_name = local.attachment_s3_bucket_name

  # Service configuration
  braintrust_org_name                                          = var.braintrust_org_name
  primary_org_name                                             = var.primary_org_name
  allowed_org_ids                                              = var.allowed_org_ids
  btql_audit_logs_strict_org_ids                               = var.btql_audit_logs_strict_org_ids
  btql_audit_logs_best_effort_org_ids                          = var.btql_audit_logs_best_effort_org_ids
  log_retention_days                                           = var.braintrust_api_log_retention_days
  enable_execute_command                                       = var.api_ecs_enable_execute_command
  braintrust_api_cpu                                           = var.braintrust_api_cpu
  braintrust_api_memory                                        = var.braintrust_api_memory
  braintrust_api_min_count                                     = var.braintrust_api_min_count
  braintrust_api_max_count                                     = var.braintrust_api_max_count
  braintrust_api_deployment_maximum_percent                    = var.braintrust_api_deployment_maximum_percent
  braintrust_api_cpu_autoscaling                               = var.braintrust_api_cpu_autoscaling
  braintrust_api_memory_autoscaling                            = var.braintrust_api_memory_autoscaling
  braintrust_api_event_loop_utilization_autoscaling            = var.braintrust_api_event_loop_utilization_autoscaling
  braintrust_api_event_loop_delay_autoscaling                  = var.braintrust_api_event_loop_delay_autoscaling
  braintrust_api_ingest_cpu                                    = var.braintrust_api_ingest_cpu
  braintrust_api_ingest_memory                                 = var.braintrust_api_ingest_memory
  braintrust_api_ingest_min_count                              = var.braintrust_api_ingest_min_count
  braintrust_api_ingest_max_count                              = var.braintrust_api_ingest_max_count
  braintrust_api_ingest_deployment_maximum_percent             = var.braintrust_api_ingest_deployment_maximum_percent
  braintrust_api_ingest_cpu_autoscaling                        = var.braintrust_api_ingest_cpu_autoscaling
  braintrust_api_ingest_memory_autoscaling                     = var.braintrust_api_ingest_memory_autoscaling
  braintrust_api_ingest_event_loop_utilization_autoscaling     = var.braintrust_api_ingest_event_loop_utilization_autoscaling
  braintrust_api_ingest_event_loop_delay_autoscaling           = var.braintrust_api_ingest_event_loop_delay_autoscaling
  braintrust_api_background_cpu                                = var.braintrust_api_background_cpu
  braintrust_api_background_memory                             = var.braintrust_api_background_memory
  braintrust_api_background_min_count                          = var.braintrust_api_background_min_count
  braintrust_api_background_max_count                          = var.braintrust_api_background_max_count
  braintrust_api_background_deployment_maximum_percent         = var.braintrust_api_background_deployment_maximum_percent
  braintrust_api_background_cpu_autoscaling                    = var.braintrust_api_background_cpu_autoscaling
  braintrust_api_background_memory_autoscaling                 = var.braintrust_api_background_memory_autoscaling
  braintrust_api_background_event_loop_utilization_autoscaling = var.braintrust_api_background_event_loop_utilization_autoscaling
  braintrust_api_background_event_loop_delay_autoscaling       = var.braintrust_api_background_event_loop_delay_autoscaling
  whitelisted_origins                                          = var.whitelisted_origins
  outbound_rate_limit_window_minutes                           = var.outbound_rate_limit_window_minutes
  outbound_rate_limit_max_requests                             = var.outbound_rate_limit_max_requests
  disable_billing_telemetry_aggregation                        = var.disable_billing_telemetry_aggregation
  billing_telemetry_log_level                                  = var.billing_telemetry_log_level
  unsafe_url_request_mode                                      = var.unsafe_url_request_mode
  url_security_dns_servers                                     = var.url_security_dns_servers
  url_security_allow_cidrs                                     = var.url_security_allow_cidrs
  extra_env_vars = merge(var.braintrust_api_extra_env_vars, local.gateway_env_vars, local.loop_runtime_lambda_env_vars, var.enable_private_dataplane ? {
    QUARANTINE_API_ACCESS_ENABLED = tostring(local.create_private_quarantine_api_access)
    QUARANTINE_API_URL            = local.quarantine_api_url != null ? local.quarantine_api_url : ""
    QUARANTINE_PROXY_URL          = ""
  } : {})
  extra_secrets = var.braintrust_api_extra_secrets

  # Quarantine VPC
  use_quarantine_vpc = var.enable_quarantine_vpc
  quarantine_vpc_id  = local.quarantine_vpc_id
  quarantine_vpc_private_subnets = var.enable_quarantine_vpc ? [
    local.quarantine_vpc_private_subnet_1_id,
    local.quarantine_vpc_private_subnet_2_id,
    local.quarantine_vpc_private_subnet_3_id
  ] : []
  quarantine_invoke_role_arn          = module.services_common.quarantine_invoke_role_arn
  quarantine_function_role_arn        = module.services_common.quarantine_function_role_arn
  quarantine_lambda_security_group_id = module.services_common.quarantine_lambda_security_group_id
  quarantine_proxy_url                = var.enable_private_dataplane ? null : local.api_ecs_quarantine_proxy_url

  # Networking
  vpc_id             = local.main_vpc_id
  private_subnet_ids = local.main_vpc_private_subnet_ids
  authorized_security_groups = merge(
    var.enable_private_dataplane ? {} : {
      "API"        = module.services_common.api_security_group_id
      "Brainstore" = module.services_common.brainstore_instance_security_group_id
    },
    var.braintrust_api_authorized_security_groups,
  )
  authorized_cidr_blocks = var.braintrust_api_authorized_cidr_blocks
  gateway_security_groups = local.create_ai_gateway ? {
    "AI Gateway" = module.gateway_ecs[0].task_security_group_id
  } : {}

  enable_private_dataplane = var.enable_private_dataplane
  enable_loop_runtime      = local.create_loop_runtime
  internal_authorized_security_groups = merge({
    "API"        = module.services_common.api_security_group_id
    "Brainstore" = module.services_common.brainstore_instance_security_group_id
    }, local.create_private_quarantine_api_access ? {
    "Quarantine PrivateLink" = aws_security_group.gateway_quarantine_privatelink_nlb[0].id
  } : {})
  loop_runtime_security_groups = local.loop_runtime_authorized_security_groups

  alb_certificate_arn            = var.braintrust_api_alb_certificate_arn
  alb_custom_domain              = var.braintrust_api_alb_custom_domain
  alb_drop_invalid_header_fields = var.braintrust_api_alb_drop_invalid_header_fields

  kms_key_arn              = local.kms_key_arn
  permissions_boundary_arn = var.permissions_boundary_arn
  ecs_cluster_arn          = module.ecs[0].cluster_arn
  ecs_cluster_name         = module.ecs[0].cluster_name
  task_role_arn            = module.services_common.api_handler_role_arn
  task_security_group_id   = module.services_common.api_security_group_id
  custom_tags              = local.all_custom_tags
}

check "legacy_ai_proxy" {
  assert {
    condition = var.use_deployment_mode_external_eks || (
      var.enable_ai_gateway && !(local.create_ingress && var.use_global_ai_proxy ? module.ingress[0].uses_legacy_ai_proxy : false)
    )
    error_message = "This deployment uses the deprecated legacy LLM proxy. A future release will remove the legacy proxy and require the Braintrust Gateway. To set up the Gateway, see https://docs.braintrust.dev/admin/self-hosting/configure/gateway#deploy-and-enable-the-gateway"
  }
}

module "ingress" {
  source = "./modules/ingress"
  count  = local.create_ingress ? 1 : 0

  deployment_name                       = var.deployment_name
  custom_domain                         = var.custom_domain
  custom_certificate_arn                = var.custom_certificate_arn
  waf_acl_id                            = var.waf_acl_id
  cloudfront_price_class                = var.cloudfront_price_class
  cloudfront_origin_read_timeout        = var.cloudfront_origin_read_timeout
  cloudfront_origin_connection_attempts = var.cloudfront_origin_connection_attempts
  cloudfront_minimum_protocol_version   = var.cloudfront_minimum_protocol_version
  use_global_ai_proxy                   = var.use_global_ai_proxy
  use_global_ai_gateway_origin          = var.use_global_ai_gateway_origin
  use_private_ai_gateway_origin         = local.enable_private_ai_gateway_origin
  global_ai_gateway_origin_domain       = var.global_ai_gateway_origin_domain
  gateway_alb_arn                       = local.enable_private_ai_gateway_origin ? module.gateway_alb[0].gateway_alb_arn : null
  gateway_alb_dns_name                  = local.enable_private_ai_gateway_origin ? trimprefix(module.gateway_ecs[0].gateway_url, "http://") : null
  gateway_cloudfront_ingress_rule_id    = local.enable_private_ai_gateway_origin ? module.gateway_alb[0].gateway_cloudfront_vpc_origin_ingress_rule_id : null
  ai_proxy_function_url                 = module.services[0].ai_proxy_url
  api_handler_function_arn              = module.services[0].api_handler_arn
  enable_ecs_api                        = local.enable_ecs_api
  enable_voice_sessions                 = var.enable_voice_sessions
  api_ecs_alb_arn                       = module.api_ecs[0].alb_arn
  api_ecs_alb_domain                    = module.api_ecs[0].alb_domain
  api_ecs_alb_https_enabled             = module.api_ecs[0].alb_https_enabled

  enable_loop_runtime                     = local.create_loop_runtime
  loop_runtime_alb_arn                    = local.create_loop_runtime ? module.loop_runtime_alb[0].loop_runtime_alb_arn : null
  loop_runtime_alb_dns_name               = local.create_loop_runtime ? module.loop_runtime_alb[0].loop_runtime_alb_dns_name : null
  loop_runtime_cloudfront_ingress_rule_id = local.create_loop_runtime ? module.loop_runtime_alb[0].loop_runtime_cloudfront_vpc_origin_ingress_rule_id : null

  custom_tags = local.all_custom_tags
}

module "services_common" {
  source = "./modules/services-common"

  deployment_name                            = var.deployment_name
  diagnostics_transcript_log_group_name      = var.diagnostics_transcript_log_group_name
  vpc_id                                     = local.main_vpc_id
  kms_key_arn                                = local.kms_key_arn
  database_secret_arn                        = local.postgres_credentials_secret_arn
  function_secret_arn                        = !var.use_deployment_mode_external_eks ? local.function_keyring_secret_arn : null
  service_token_secret_arn                   = !var.use_deployment_mode_external_eks ? local.service_token_keyring_secret_arn : null
  brainstore_license_key_secret_arn          = local.brainstore_license_key_secret_arn
  brainstore_license_key_kms_key_arn         = local.brainstore_license_key_kms_key_arn
  internal_observability_api_key_secret_arn  = local.internal_observability_api_key_secret_arn
  brainstore_custom_ca_bundle_secret_arn     = !var.use_deployment_mode_external_eks ? var.custom_ca_bundle_secret_arn : null
  brainstore_custom_ca_bundle_kms_key_arn    = !var.use_deployment_mode_external_eks ? var.custom_ca_bundle_kms_key_arn : null
  brainstore_s3_bucket_arn                   = module.storage.brainstore_bucket_arn
  brainstore_s3_bucket_kms_key_arn           = var.existing_brainstore_s3_bucket_kms_key_arn
  code_bundle_s3_bucket_arn                  = module.storage.code_bundle_bucket_arn
  lambda_responses_s3_bucket_arn             = module.storage.lambda_responses_bucket_arn
  attachment_s3_bucket_arn                   = local.attachment_s3_bucket_arn
  attachment_s3_bucket_kms_key_arn           = local.attachment_s3_bucket_kms_key_arn
  external_attachment_s3_bucket_arns         = var.external_attachment_s3_bucket_arns
  external_attachment_s3_bucket_kms_key_arns = var.external_attachment_s3_bucket_kms_key_arns
  service_additional_policy_arns             = var.service_additional_policy_arns
  brainstore_additional_policy_arns          = var.brainstore_additional_policy_arns
  brainstore_enable_export                   = var.brainstore_enable_export
  s3_export_assume_role_arns                 = var.s3_export_assume_role_arns
  permissions_boundary_arn                   = var.permissions_boundary_arn
  eks_cluster_arn                            = var.existing_eks_cluster_arn
  eks_namespace                              = var.eks_namespace
  enable_eks_pod_identity                    = var.enable_eks_pod_identity
  enable_eks_irsa                            = var.enable_eks_irsa
  enable_ecs                                 = local.create_ecs_api
  api_ecs_enable_execute_command             = var.api_ecs_enable_execute_command
  enable_brainstore_ec2_ssm                  = var.enable_brainstore_ec2_ssm
  custom_tags                                = local.all_custom_tags
  override_api_iam_role_trust_policy         = var.override_api_iam_role_trust_policy
  override_brainstore_iam_role_trust_policy  = var.override_brainstore_iam_role_trust_policy
  enable_quarantine_vpc                      = var.enable_quarantine_vpc
  quarantine_vpc_id                          = local.quarantine_vpc_id
}

module "brainstore" {
  source = "./modules/brainstore-ec2"
  count  = local.create_brainstore_ec2 ? 1 : 0

  deployment_name                               = var.deployment_name
  legacy_filesystem_tuning                      = var.brainstore_legacy_filesystem_tuning
  instance_count                                = var.brainstore_instance_count
  instance_type                                 = var.brainstore_instance_type
  instance_key_pair_name                        = var.brainstore_instance_key_pair_name
  port                                          = var.brainstore_port
  license_key_secret_arn                        = local.brainstore_license_key_secret_arn
  license_key_secret_version                    = local.brainstore_license_key_secret_version
  version_override                              = var.brainstore_version_override
  skip_pg_for_brainstore_objects                = var.skip_pg_for_brainstore_objects
  extra_env_vars                                = var.brainstore_extra_env_vars
  extra_env_vars_writer                         = var.brainstore_extra_env_vars_writer
  writer_instance_count                         = var.brainstore_writer_instance_count
  writer_instance_type                          = var.brainstore_writer_instance_type
  automation_writer_instance_count              = var.brainstore_automation_writer_instance_count
  automation_writer_min_capacity                = var.brainstore_automation_writer_min_capacity
  automation_writer_max_capacity                = var.brainstore_automation_writer_max_capacity
  automation_writer_target_cpu_utilization      = var.brainstore_automation_writer_target_cpu_utilization
  automation_writer_target_memory_utilization   = var.brainstore_automation_writer_target_memory_utilization
  automation_writer_instance_type               = var.brainstore_automation_writer_instance_type
  extra_env_vars_automation_writer              = var.brainstore_extra_env_vars_automation_writer
  cache_file_size_automation_writer             = var.brainstore_cache_file_size_automation_writer
  fast_reader_instance_count                    = var.brainstore_fast_reader_instance_count
  fast_reader_instance_type                     = var.brainstore_fast_reader_instance_type
  extra_env_vars_fast_reader                    = var.brainstore_extra_env_vars_fast_reader
  cache_file_size_fast_reader                   = var.brainstore_cache_file_size_fast_reader
  braintrust_api_url                            = local.internal_api_url
  ai_proxy_url_ssm_parameter                    = local.brainstore_ai_proxy_url_ssm_parameter
  monitoring_telemetry                          = var.monitoring_telemetry
  database_host                                 = local.postgres_host
  database_port                                 = module.database.postgres_database_port
  database_secret_arn                           = local.postgres_credentials_secret_arn
  function_secret_arn                           = local.function_keyring_secret_arn == null ? module.services_common.function_tools_secret_arn : local.function_keyring_secret_arn
  service_token_secret_arn                      = local.service_token_keyring_secret_arn == null ? module.services_common.function_tools_secret_arn : local.service_token_keyring_secret_arn
  custom_ca_bundle_secret_arn                   = var.custom_ca_bundle_secret_arn
  brainstore_s3_bucket_arn                      = module.storage.brainstore_bucket_arn
  lambda_responses_s3_bucket_arn                = module.storage.lambda_responses_bucket_arn
  code_bundle_s3_bucket_arn                     = module.storage.code_bundle_bucket_arn
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_enabled                = local.create_internal_observability_secret
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region
  brainstore_instance_security_group_id         = module.services_common.brainstore_instance_security_group_id
  vpc_id                                        = local.main_vpc_id
  redis_url_secret_arn                          = module.redis.redis_url_secret_arn
  redis_url_secret_version_id                   = module.redis.redis_url_secret_version_id
  authorized_security_groups = merge(
    merge(
      {
        "API" = module.services_common.api_security_group_id
      },
      # This is a deprecated security group that will be removed in the future
      !var.use_deployment_mode_external_eks ? { "Lambda Services" = module.services[0].lambda_security_group_id } : {}
    ),
    local.bastion_security_group,
  )
  loop_runtime_security_groups = local.loop_runtime_authorized_security_groups
  authorized_security_groups_ssh = merge(
    local.bastion_security_group,
    local.instance_connect_endpoint_security_group
  )

  private_subnet_ids = [
    local.main_vpc_private_subnet_1_id,
    local.main_vpc_private_subnet_2_id,
    local.main_vpc_private_subnet_3_id
  ]

  kms_key_arn                = local.kms_key_arn
  brainstore_iam_role_name   = module.services_common.brainstore_iam_role_name
  custom_tags                = local.all_custom_tags
  custom_post_install_script = var.brainstore_custom_post_install_script
  cache_file_size_reader     = var.brainstore_cache_file_size_reader
  cache_file_size_writer     = var.brainstore_cache_file_size_writer
  locks_s3_path              = var.brainstore_locks_s3_path
}
