module "kms" {
  source = "./modules/kms"
  count  = var.kms_key_arn == "" ? 1 : 0

  deployment_name         = var.deployment_name
  additional_key_policies = var.additional_kms_key_policies
  enable_kms_key_freeze   = var.enable_kms_key_freeze
  custom_tags             = local.all_custom_tags
}

module "loop_runtime_sandbox_ca_key" {
  source = "./modules/loop-runtime-sandbox-ca-key"

  create_key      = var.create_loop_runtime_sandbox_ca_key
  deployment_name = var.deployment_name
  custom_tags     = local.all_custom_tags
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
  # BraintrustDeploymentName is merged last, after the APN tag, so a caller tag
  # can't change it. IAM conditions and the KMS tag scope rely on it.
  all_custom_tags = merge(
    var.custom_tags,
    local.apn_partner_tags,
    { BraintrustDeploymentName = var.deployment_name },
  )

  kms_key_arn = var.kms_key_arn != "" ? var.kms_key_arn : module.kms[0].key_arn

  # A caller-owned key, else the module-created key, else none.
  # The object wrapper keeps the null check known when a caller-created key's ARN is not.
  loop_runtime_sandbox_ca_kms_key = var.existing_loop_runtime_sandbox_ca_kms_key != null ? {
    arn = var.existing_loop_runtime_sandbox_ca_kms_key.arn
  } : module.loop_runtime_sandbox_ca_key.key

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
  # Assembles a module-owned URL secret when services should not use the URL secret from module.database.
  use_assembled_database_url = local.use_postgres_connection_override || !var.create_database
  postgres_credentials_secret_arn = (
    var.create_database
    ? coalesce(
      try(var.postgres_connection_override.credentials_secret_arn, null),
      module.database.postgres_database_secret_arn,
    )
    : var.existing_postgres_connection.credentials_secret_arn
  )
  postgres_credentials = jsondecode(data.aws_secretsmanager_secret_version.postgres_credentials.secret_string)
  postgres_username    = local.postgres_credentials.username
  postgres_password    = local.postgres_credentials.password
  postgres_host = (
    var.create_database
    ? coalesce(
      try(var.postgres_connection_override.host, null),
      module.database.postgres_database_address,
    )
    : var.existing_postgres_connection.host
  )
  postgres_port = (
    var.create_database
    ? module.database.postgres_database_port
    : var.existing_postgres_connection.port
  )
  database_credentials_kms_key_arn = var.create_database ? null : var.existing_postgres_connection.credentials_kms_key_arn
  database_url_override_suffix = substr(sha1(join("|", concat(
    [
      try(coalesce(var.postgres_connection_override.host, ""), ""),
      try(coalesce(var.postgres_connection_override.credentials_secret_arn, ""), ""),
    ],
    var.create_database ? [] : [
      var.existing_postgres_connection.host,
      var.existing_postgres_connection.credentials_secret_arn,
      tostring(var.existing_postgres_connection.port),
    ],
  ))), 0, 8)
  database_url_secret_arn = (
    local.use_assembled_database_url
    ? aws_secretsmanager_secret.database_url_override[0].arn
    : module.database.postgres_database_url_secret_arn
  )
  database_url_secret_version_id = (
    local.use_assembled_database_url
    ? aws_secretsmanager_secret_version.database_url_override[0].version_id
    : module.database.postgres_database_url_secret_version_id
  )

  # API ECS and the private gateway are always created outside external EKS mode.
  create_ecs_api                = !var.use_deployment_mode_external_eks
  create_ai_gateway             = !var.use_deployment_mode_external_eks
  ecs_backlog_namespace         = var.brainstore_writer_backlog_autoscaling != null && (local.enable_brainstore_ecs_fleets || local.enable_brainstore_dedicated_compute) ? "Braintrust/${var.deployment_name}/ECSReaders" : null
  create_brainstore_ec2         = !var.use_deployment_mode_external_eks
  enable_internal_observability = local.use_existing_internal_observability_secret || trimspace(nonsensitive(var.internal_observability_api_key)) != ""

  use_existing_internal_observability_secret = var.existing_internal_observability_api_key_secret != null
  # Secret is shared by API ECS, gateway ECS, and Brainstore EC2 (Datadog agent).
  # The module creates it only when the caller doesn't supply one.
  use_internal_observability_secret = local.enable_internal_observability && (
    local.create_ecs_api || local.create_ai_gateway || local.create_brainstore_ec2
  )
  create_internal_observability_secret   = local.use_internal_observability_secret && !local.use_existing_internal_observability_secret
  use_existing_brainstore_license_secret = var.existing_brainstore_license_key_secret != null
  brainstore_license_key_kms_key_arn     = !var.use_deployment_mode_external_eks && local.use_existing_brainstore_license_secret ? var.existing_brainstore_license_key_secret.kms_key_arn : null
  create_brainstore_license_secret       = !var.use_deployment_mode_external_eks && !local.use_existing_brainstore_license_secret
  # Sandbox Service reads the license itself, so it needs the key that encrypts
  # it: the caller's key for an existing secret, the deployment key otherwise.
  sandbox_service_license_kms_key_arn = local.use_existing_brainstore_license_secret ? local.brainstore_license_key_kms_key_arn : local.kms_key_arn
  # Each sandbox flag has one job: create_* owns infrastructure lifetime and
  # enable_sandbox_service selects Loop's backend.
  create_sandbox_service      = local.create_loop_runtime && var.create_sandbox_service
  create_loop_runtime_microvm = local.create_loop_runtime && var.create_loop_runtime_microvm
  use_sandbox_service         = local.create_sandbox_service && var.enable_sandbox_service
  brainstore_license_key_secret_arn = !var.use_deployment_mode_external_eks ? (
    local.use_existing_brainstore_license_secret ? var.existing_brainstore_license_key_secret.arn : aws_secretsmanager_secret.brainstore_license_key[0].arn
  ) : ""
  brainstore_license_key_secret_version = !var.use_deployment_mode_external_eks ? (
    local.use_existing_brainstore_license_secret ? one([
      for version in data.aws_secretsmanager_secret_versions.brainstore_license_key[0].versions : version.version_id
      if contains(version.version_stages, "AWSCURRENT")
    ]) : aws_secretsmanager_secret_version.brainstore_license_key[0].version_id
  ) : ""
  internal_observability_api_key_secret_arn = !local.use_internal_observability_secret ? "" : (
    local.use_existing_internal_observability_secret ? var.existing_internal_observability_api_key_secret.arn : aws_secretsmanager_secret.internal_observability_api_key[0].arn
  )
  internal_observability_api_key_secret_version = !local.use_internal_observability_secret ? "" : (
    local.use_existing_internal_observability_secret ? data.aws_secretsmanager_secret_version.internal_observability_api_key[0].version_id : aws_secretsmanager_secret_version.internal_observability_api_key[0].version_id
  )

  create_ingress = !var.use_deployment_mode_external_eks && !var.enable_private_dataplane
  api_url        = var.enable_private_dataplane ? (var.braintrust_api_alb_custom_domain == null ? null : "https://${var.braintrust_api_alb_custom_domain}") : (local.create_ingress ? module.ingress[0].api_url : null)
  enable_voice_sessions = (
    coalesce(var.enable_voice_sessions, !var.use_deployment_mode_external_eks && var.braintrust_api_version_override == null)
    # Let private_dataplane_requirements report a missing customer domain.
    && !(var.enable_private_dataplane && var.braintrust_api_alb_custom_domain == null)
  )
  voice_session_ws_base_url      = local.enable_voice_sessions ? replace(var.custom_domain != null ? "https://${var.custom_domain}" : local.api_url, "https://", "wss://") : null
  internal_api_url               = local.create_ecs_api ? (var.enable_private_dataplane ? module.api_ecs[0].internal_url : module.api_ecs[0].http_url) : null
  api_ecs_url_ssm_parameter_name = "/braintrust/${var.deployment_name}/ecs-api-url"

  # SSM parameter selector passed to Brainstore. Pinned to a specific version
  # ("<name>:<version>") so a URL change (e.g. HTTP -> HTTPS) bumps the
  # version, changes the launch template, and triggers a rolling instance
  # refresh.
  # Index the instance to avoid the module-wide dependency from a splat, which
  # cycles through API services waiting on Brainstore.
  brainstore_ai_proxy_url_ssm_parameter = (
    local.create_ecs_api
    ? "${local.api_ecs_url_ssm_parameter_name}:${module.api_ecs[0].url_ssm_parameter_version}"
    : null
  )

  # Quarantine UDF LLM proxy URL (QUARANTINE_PROXY_URL on API ECS).
  # Public mode: explicit quarantine_proxy_url override → PrivateLink VPC
  # endpoint /v1/proxy when use_private_gateway_quarantine_proxy with managed or
  # existing VPCs → else the CloudFront API URL /v1/proxy.
  # The CloudFront fallback requires quarantine HTTPS egress (NAT in managed VPCs).
  # Do not use the API ECS ALB or gateway ALB DNS: those are private to the
  # main VPC, and quarantine is not peered to it. Do not build this URL from
  # a request Host header.
  # Private mode uses one API endpoint.
  # Opt-in private-gateway wiring for quarantine (PrivateLink NLB→ALB + URL).
  wire_quarantine_to_private_gateway = (
    !var.enable_private_dataplane &&
    var.use_private_gateway_quarantine_proxy &&
    local.create_ai_gateway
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
  # it to /v1. The domain does not depend on the API task definition.
  cloudfront_quarantine_proxy_url = (
    local.create_ecs_api && local.create_ingress ? "${trimsuffix(module.ingress[0].api_url, "/")}/v1/proxy" : null
  )
  api_ecs_quarantine_proxy_url = (
    var.enable_private_dataplane ? (local.create_private_quarantine_api_access ? "${local.quarantine_api_url}/v1/proxy" : null) : (
      local.quarantine_proxy_url_override != null ? local.quarantine_proxy_url_override : (
        local.quarantine_gateway_privatelink_proxy_url != null
        ? local.quarantine_gateway_privatelink_proxy_url
        : local.cloudfront_quarantine_proxy_url
      )
    )
  )
  # GATEWAY_URL is a base URL; api-ts appends its own paths.
  gateway_env_vars = local.create_ai_gateway ? {
    GATEWAY_URL = module.gateway_ecs[0].gateway_url
  } : {}

  # Internal-only. Validation rejects external EKS, so the burst readers always
  # run next to the ECS API.
  enable_brainstore_burst_readers = local.create_ecs_api && var.enable_brainstore_burst_readers
  # Internal-only. Validation rejects external EKS, so the pools always run next
  # to the ECS API.
  enable_brainstore_dedicated_compute = local.create_ecs_api && var.enable_brainstore_dedicated_compute
  brainstore_pools_api_env_vars       = local.enable_brainstore_dedicated_compute ? module.brainstore_pools[0].api_env_vars : {}
  brainstore_version = (
    var.brainstore_version_override != null && var.brainstore_version_override != ""
    ? var.brainstore_version_override
    : jsondecode(file("${path.module}/modules/brainstore-ec2/VERSIONS.json"))["brainstore"]
  )
  brainstore_burst_reader_api_env_vars = local.enable_brainstore_burst_readers ? {
    BRAINSTORE_BURST_READER_URL = module.brainstore_burst_readers[0].url
  } : {}
  # Internal-only, like the burst readers. The API sends a share of default and
  # fast reader queries to these fleets, as set by its reader ramp flag.
  enable_brainstore_ecs_readers      = local.create_ecs_api && var.enable_brainstore_ecs_readers
  enable_brainstore_ecs_fast_readers = local.create_ecs_api && var.enable_brainstore_ecs_fast_readers
  brainstore_ecs_reader_api_env_vars = merge(
    local.enable_brainstore_ecs_readers ? {
      BRAINSTORE_ECS_READER_URL = module.brainstore_ecs_readers[0].url
    } : {},
    local.enable_brainstore_ecs_fast_readers ? {
      BRAINSTORE_ECS_FAST_READER_URL = module.brainstore_ecs_fast_readers[0].url
    } : {},
  )
  # The ECS reader fleets run on EC2 hosts in the deployment's ECS cluster.
  ecs_capacity_providers = concat(
    local.enable_brainstore_burst_readers ? [module.brainstore_burst_readers[0].capacity_provider_name] : [],
    local.enable_brainstore_ecs_readers ? [module.brainstore_ecs_readers[0].capacity_provider_name] : [],
    local.enable_brainstore_ecs_fast_readers ? [module.brainstore_ecs_fast_readers[0].capacity_provider_name] : [],
  )
  enable_brainstore_ecs_fleets = local.enable_brainstore_burst_readers || local.enable_brainstore_ecs_readers || local.enable_brainstore_ecs_fast_readers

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

  loop_runtime_ai_proxy_url = local.create_ai_gateway ? "${module.gateway_ecs[0].gateway_url}/v1/proxy" : null
  loop_runtime_env_vars = merge(
    var.enable_private_dataplane && local.api_url != null ? {
      BRAINTRUST_PUBLIC_API_URL = local.api_url
    } : {},
    # Existing registrations can use the CloudFront distribution URL.
    local.create_ingress && var.custom_domain != null && !contains(keys(var.loop_runtime_extra_env_vars), "BRAINTRUST_PUBLIC_API_URL") ? {
      BRAINTRUST_PUBLIC_API_URL           = "https://${var.custom_domain}"
      LOOP_RUNTIME_ADDITIONAL_ORG_API_URL = local.api_url
    } : {},
    var.loop_runtime_extra_env_vars,
    var.enable_private_dataplane ? {
      BRAINTRUST_API_URL        = local.internal_api_url
      LOOP_RUNTIME_AI_PROXY_URL = local.loop_runtime_ai_proxy_url
    } : {},
  )

  # Only wire per-deployment backend URLs into Lambdas that call them. Do not
  # merge GATEWAY_URL into MigrateDatabaseFunction or crons — that changes their
  # env hash and re-runs migrations or replaces unrelated functions.
  # AutomationCron gets LOOP_RUNTIME_URL only (not GATEWAY_URL): ECS disables
  # in-process automation cron, so windowed Loop automations run in that Lambda.
  loop_runtime_lambda_env_services = toset(["AutomationCron"])
  loop_runtime_lambda_env_vars = local.create_loop_runtime ? {
    LOOP_RUNTIME_URL = module.loop_runtime_alb[0].loop_runtime_url
  } : {}
  main_vpc_private_subnet_ids = [
    local.main_vpc_private_subnet_1_id,
    local.main_vpc_private_subnet_2_id,
    local.main_vpc_private_subnet_3_id,
  ]

  # The API writes attachments here and Brainstore lists and deletes them during cleanup.
  attachment_s3_bucket_arn         = var.existing_attachment_s3_bucket_arn
  attachment_s3_bucket_kms_key_arn = var.existing_attachment_s3_bucket_kms_key_arn
  attachment_s3_bucket_name        = var.existing_attachment_s3_bucket_arn != null ? split(":::", var.existing_attachment_s3_bucket_arn)[1] : null
  brainstore_attachment_env_vars   = local.attachment_s3_bucket_name == null ? {} : { BRAINSTORE_ATTACHMENT_URI = "s3://${local.attachment_s3_bucket_name}" }
  enable_private_ai_gateway_origin = local.create_ai_gateway && !var.enable_private_dataplane
  service_extra_env_vars = merge(
    var.service_extra_env_vars,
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

  deployment_name         = var.deployment_name
  vpc_name                = "main"
  create_sandbox_subnets  = local.create_sandbox_service
  vpc_cidr                = var.vpc_cidr
  api_task_secondary_cidr = var.vpc_api_task_secondary_cidr
  endpoint_authorized_security_groups = local.create_ecs_api ? {
    API = module.services_common.api_security_group_id
  } : {}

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
  create_database                     = var.create_database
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

  kms_key_arn         = local.kms_key_arn
  monitoring_role_arn = module.iam.db_monitoring_role_arn
  custom_tags         = local.all_custom_tags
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
  create_redis                 = var.create_redis
  existing_redis_host          = var.existing_redis_host
  existing_redis_port          = var.existing_redis_port
  use_redis_replication_group  = var.use_redis_replication_group
  redis_instance_type          = var.redis_instance_type
  redis_version                = var.redis_version
  apply_immediately            = var.redis_apply_immediately
  custom_tags                  = local.all_custom_tags
}

module "storage" {
  source = "./modules/storage"

  deployment_name                     = var.deployment_name
  kms_key_arn                         = local.kms_key_arn
  create_brainstore_s3_bucket         = var.create_brainstore_s3_bucket
  existing_brainstore_s3_bucket_arn   = var.existing_brainstore_s3_bucket_arn
  brainstore_s3_bucket_retention_days = var.brainstore_s3_bucket_retention_days
  # Keep count known when the caller creates its bucket in the same apply.
  create_sandbox_filesystems_bucket = local.create_sandbox_service && (
    var.create_sandbox_filesystems_bucket != null
    ? var.create_sandbox_filesystems_bucket
    : var.existing_sandbox_filesystems_bucket_arn == null
  )
  existing_sandbox_filesystems_bucket_arn        = local.create_sandbox_service ? var.existing_sandbox_filesystems_bucket_arn : null
  sandbox_checkpoint_retention_days              = var.sandbox_checkpoint_retention_days
  brainstore_locks_s3_path                       = var.brainstore_locks_s3_path
  s3_additional_allowed_origins                  = var.s3_additional_allowed_origins
  s3_code_bundle_additional_allowed_origins      = var.s3_code_bundle_additional_allowed_origins
  s3_lambda_responses_additional_allowed_origins = var.s3_lambda_responses_additional_allowed_origins
  enable_s3_bucket_abac                          = var.enable_s3_bucket_abac
  manage_s3_public_access_block                  = var.manage_s3_public_access_block
  manage_s3_bucket_policies                      = var.create_iam
  s3_server_access_logging                       = var.s3_server_access_logging
  custom_tags                                    = local.all_custom_tags
}

module "services" {
  source = "./modules/services"
  count  = !var.use_deployment_mode_external_eks ? 1 : 0

  brainstore_deployment_id = local.brainstore_deployment_id

  deployment_name             = var.deployment_name
  lambda_version_tag_override = local.lambda_version_tag
  invoke_database_migrations  = var.invoke_database_migrations

  brainstore_pools_env_vars = local.enable_brainstore_dedicated_compute ? module.brainstore_pools[0].billing_env_vars : {}

  # Telemetry
  monitoring_telemetry = var.monitoring_telemetry

  # Data stores
  postgres_username = local.postgres_username
  postgres_password = local.postgres_password
  postgres_host     = local.postgres_host
  postgres_port     = local.postgres_port

  use_redis_replication_group = var.use_redis_replication_group
  redis_auth_token            = module.redis.redis_auth_token
  redis_host                  = module.redis.redis_endpoint
  redis_port                  = module.redis.redis_port

  brainstore_enabled         = true
  brainstore_default         = var.brainstore_default
  brainstore_hostname        = module.brainstore[0].dns_name
  brainstore_writer_hostname = var.brainstore_writer_instance_count > 0 ? module.brainstore[0].writer_dns_name : null
  brainstore_s3_bucket_name  = module.storage.brainstore_bucket_id
  brainstore_port            = module.brainstore[0].port
  brainstore_etl_batch_size  = var.brainstore_etl_batch_size

  # Storage
  code_bundle_bucket_arn = module.storage.code_bundle_bucket_arn

  # Service configuration
  braintrust_org_name = var.braintrust_org_name
  extra_env_vars      = local.service_extra_env_vars

  # Billing usage telemetry
  disable_billing_telemetry_aggregation = var.disable_billing_telemetry_aggregation
  billing_telemetry_log_level           = var.billing_telemetry_log_level
  enable_scheduled_jobs                 = var.enable_scheduled_jobs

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

  # External IAM mode writes no Lambda permission or S3 bucket policy, so the Lambda
  # permissions for the kept EventBridge rules belong to security there. This follows
  # storage's manage_s3_bucket_policies.
  manage_lambda_permissions = var.create_iam

  kms_key_arn                         = local.kms_key_arn
  automation_cron_role_arn            = module.iam.automation_cron_role_arn
  billing_cron_role_arn               = module.iam.billing_cron_role_arn
  catchup_etl_role_arn                = module.iam.catchup_etl_role_arn
  automation_cron_schedule_role_arn   = module.iam.automation_cron_schedule_role_arn
  billing_cron_schedule_role_arn      = module.iam.billing_cron_schedule_role_arn
  catchup_etl_schedule_role_arn       = module.iam.catchup_etl_schedule_role_arn
  migrate_database_role_arn           = module.iam.migrate_database_role_arn
  quarantine_pruner_role_arn          = module.iam.quarantine_pruner_role_arn
  quarantine_pruner_schedule_role_arn = module.iam.quarantine_pruner_schedule_role_arn
  quarantine_warmup_role_arn          = module.iam.quarantine_warmup_role_arn
  api_security_group_id               = module.services_common.api_security_group_id
  function_tools_secret_key           = local.function_secret_key
  service_token_secret_key            = local.service_token_secret_key
  quarantine_function_role_arn        = module.iam.quarantine_function_role_arn
  quarantine_lambda_security_group_id = module.services_common.quarantine_lambda_security_group_id
  custom_tags                         = local.all_custom_tags

  # Observability
  internal_observability_api_key                = length(data.aws_secretsmanager_secret_version.internal_observability_api_key) > 0 ? data.aws_secretsmanager_secret_version.internal_observability_api_key[0].secret_string : var.internal_observability_api_key
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region
  internal_observability_trace_disabled_plugins = var.internal_observability_trace_disabled_plugins
}

module "ecs" {
  source = "./modules/ecs"
  count  = local.create_ecs_api ? 1 : 0

  deployment_name                       = var.deployment_name
  diagnostics_transcript_log_group_name = var.diagnostics_transcript_log_group_name
  kms_key_arn                           = local.kms_key_arn
  container_insights                    = var.container_insights
  capacity_providers                    = local.ecs_capacity_providers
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

  deployment_name         = var.deployment_name
  kms_key_arn             = local.kms_key_arn
  task_execution_role_arn = module.iam.gateway_task_execution_role_arn
  task_role_arn           = module.iam.gateway_task_role_arn
  vpc_id                  = local.main_vpc_id
  private_subnet_ids      = local.main_vpc_private_subnet_ids
  ecs_cluster_arn         = module.ecs[0].cluster_arn
  ecs_cluster_name        = module.ecs[0].cluster_name
  container_image = format(
    "public.ecr.aws/braintrust/gateway:%s",
    var.ai_gateway_version_override != null ? var.ai_gateway_version_override : jsondecode(file("${path.module}/modules/gateway-ecs/VERSIONS.json"))["gateway"]
  )
  cpu                         = var.ai_gateway_cpu
  alb_idle_timeout            = var.ai_gateway_alb_idle_timeout
  memory                      = var.ai_gateway_memory
  cpu_architecture            = var.ai_gateway_cpu_architecture
  min_capacity                = var.ai_gateway_min_capacity
  max_capacity                = var.ai_gateway_max_capacity
  target_cpu_utilization      = var.ai_gateway_target_cpu_utilization
  target_memory_utilization   = var.ai_gateway_target_memory_utilization
  log_retention_days          = var.ai_gateway_log_retention_days
  redis_url_secret_arn        = module.redis.redis_url_secret_arn
  redis_url_secret_version_id = module.redis.redis_url_secret_version_id
  redis_port                  = module.redis.redis_port
  redis_security_group_id     = module.redis.redis_security_group_id
  manage_redis_ingress        = var.create_redis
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
  custom_tags                           = local.all_custom_tags
  brainstore_license_key_secret_arn     = local.brainstore_license_key_secret_arn
  brainstore_license_key_secret_version = local.brainstore_license_key_secret_version
  enable_execute_command                = var.ai_gateway_enable_execute_command
  org_name                              = var.braintrust_org_name
  allowed_org_ids                       = var.allowed_org_ids
  usage_signing_key                     = var.ai_gateway_usage_signing_key
  braintrust_app_url                    = var.ai_gateway_braintrust_app_url
  braintrust_api_url                    = local.internal_api_url
  unsafe_url_request_mode               = var.unsafe_url_request_mode
  url_security_dns_servers              = var.url_security_dns_servers
  url_security_allow_cidrs              = var.url_security_allow_cidrs

  # Observability
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_enabled                = local.use_internal_observability_secret
  internal_observability_agent_enabled          = var.internal_observability_gateway_agent_enabled
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region
  internal_observability_trace_disabled_plugins = var.internal_observability_trace_disabled_plugins
  monitoring_telemetry                          = var.monitoring_telemetry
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
  count  = local.create_loop_runtime_microvm ? 1 : 0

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

module "sandbox_service" {
  source = "./modules/sandbox-service"
  count  = local.create_sandbox_service ? 1 : 0

  deployment_name = var.deployment_name
  vpc_id          = local.main_vpc_id
  private_subnet_ids = var.create_vpc ? module.main_vpc[0].sandbox_private_subnet_ids : [
    var.sandbox_service_existing_private_subnet_1_id,
    var.sandbox_service_existing_private_subnet_2_id,
    var.sandbox_service_existing_private_subnet_3_id,
  ]
  manage_existing_subnet_network_acl = !var.create_vpc && var.sandbox_service_manage_existing_subnet_network_acl
  data_plane_subnet_ids              = local.main_vpc_private_subnet_ids
  authorized_security_groups = merge(var.sandbox_service_authorized_security_groups, {
    "Loop Runtime" = module.loop_runtime_ecs[0].task_security_group_id
  })
  operator_role_arn     = var.sandbox_service_operator_role_arn
  checkpoint_bucket_id  = module.storage.sandbox_filesystems_bucket_id
  checkpoint_bucket_arn = module.storage.sandbox_filesystems_bucket_arn
  checkpoint_bucket_kms_key_arn = (
    var.existing_sandbox_filesystems_bucket_arn != null
    ? var.existing_sandbox_filesystems_bucket_kms_key_arn
    : local.kms_key_arn
  )
  instance_types                        = var.sandbox_worker_instance_types
  permissions_boundary_arn              = var.permissions_boundary_arn
  log_retention_days                    = var.loop_runtime_log_retention_days
  custom_tags                           = local.all_custom_tags
  brainstore_license_key_secret_arn     = local.brainstore_license_key_secret_arn
  brainstore_license_key_secret_version = local.brainstore_license_key_secret_version
  brainstore_license_key_kms_key_arn    = local.sandbox_service_license_kms_key_arn
  monitoring_telemetry                  = var.monitoring_telemetry
  internal_observability_enabled        = local.enable_internal_observability
  internal_observability_env_name       = var.internal_observability_env_name
  version_override                      = var.loop_runtime_version_override
}

locals {
  # Any target group change redeploys Loop's ECS service. Sandbox Service is
  # attached when Loop switches to it, so deploying the fleet beside Lambda
  # does not restart Loop. MicroVMs stay attached while their infrastructure
  # exists, so running MicroVMs keep outbound access after the switch.
  # Distinct keys make removing a backend destroy its port 4002 rule before the
  # security group it references. The MicroVM key matches existing state.
  sandbox_egress_gateway_target_group_arns = merge(
    local.use_sandbox_service ? { "Sandbox Service egress gateway" = module.sandbox_service[0].egress_gateway_target_group_arn } : {},
    local.create_loop_runtime_microvm ? { "Loop Sandbox Egress Gateway" = module.loop_runtime_sandbox_aws_microvm[0].egress_gateway_target_group_arn } : {},
  )
  sandbox_egress_gateway_security_groups = merge(
    local.use_sandbox_service ? { "Sandbox Service egress gateway" = module.sandbox_service[0].egress_gateway_security_group_id } : {},
    local.create_loop_runtime_microvm ? { "Loop Sandbox Egress Gateway" = module.loop_runtime_sandbox_aws_microvm[0].egress_gateway_security_group_id } : {},
  )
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

  sandbox_ca_kms_key = local.loop_runtime_sandbox_ca_kms_key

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

  sandbox_egress_gateway_target_group_arns          = local.sandbox_egress_gateway_target_group_arns
  sandbox_egress_gateway_authorized_security_groups = local.sandbox_egress_gateway_security_groups

  sandbox_service = var.enable_sandbox_service ? {
    endpoint              = module.sandbox_service[0].endpoint
    image                 = module.sandbox_service[0].sandbox_image
    egress_gateway_url    = "http://${module.sandbox_service[0].egress_gateway_dns_name}:4002"
    client_tls_secret_arn = module.sandbox_service[0].client_tls_secret_arn
    cluster_name          = module.sandbox_service[0].cluster_name
    kubernetes_api_url    = module.sandbox_service[0].kubernetes_api_url
    kubernetes_ca         = module.sandbox_service[0].kubernetes_ca
  } : null
  sandbox_env_vars                 = var.enable_sandbox_service ? {} : module.loop_runtime_sandbox_aws_microvm[0].sandbox_env_vars
  create_sandbox_task_role_policy  = local.create_loop_runtime_microvm
  additional_task_role_policy_json = local.create_loop_runtime_microvm ? module.loop_runtime_sandbox_aws_microvm[0].task_role_policy_json : jsonencode({ Version = "2012-10-17", Statement = [] })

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
  extra_env_vars  = local.loop_runtime_env_vars
  extra_secrets   = var.loop_runtime_extra_secrets

  internal_observability_enabled                = local.use_internal_observability_secret
  internal_observability_agent_enabled          = var.internal_observability_loop_runtime_agent_enabled
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region

  custom_tags = local.all_custom_tags
}

resource "aws_vpc_security_group_egress_rule" "sandbox_egress_gateway_to_loop" {
  count                        = local.create_sandbox_service ? 1 : 0
  security_group_id            = module.sandbox_service[0].egress_gateway_security_group_id
  referenced_security_group_id = module.loop_runtime_ecs[0].task_security_group_id
  from_port                    = 4002
  to_port                      = 4002
  ip_protocol                  = "tcp"
  description                  = "Sandbox egress gateway access to Loop runtime"
  tags                         = merge(local.all_custom_tags, { BraintrustDeploymentName = var.deployment_name })
}

module "api_ecs" {
  source = "./modules/api-ecs"
  count  = local.create_ecs_api ? 1 : 0

  brainstore_deployment_id = local.brainstore_deployment_id
  database_migration_id    = module.services[0].database_migration_id

  deployment_name      = var.deployment_name
  api_version_override = local.api_version_tag

  enable_voice_sessions     = local.enable_voice_sessions
  voice_session_ws_base_url = local.voice_session_ws_base_url

  # Telemetry
  monitoring_telemetry                          = var.monitoring_telemetry
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_enabled                = local.use_internal_observability_secret
  internal_observability_agent_enabled          = var.internal_observability_api_ecs_agent_enabled
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region
  internal_observability_trace_disabled_plugins = var.internal_observability_trace_disabled_plugins

  # Data stores
  database_url_secret_arn     = local.database_url_secret_arn
  redis_url_secret_arn        = module.redis.redis_url_secret_arn
  redis_url_secret_version_id = module.redis.redis_url_secret_version_id
  function_tools_secret_arn   = module.services_common.function_tools_secret_arn
  custom_ca_bundle_secret_arn = var.custom_ca_bundle_secret_arn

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
  extra_env_vars                                               = var.braintrust_api_extra_env_vars
  extra_env_vars_by_service = {
    for svc in ["braintrust-api", "braintrust-api-ingest", "braintrust-api-background"] :
    svc => var.service_extra_env_vars[svc]
  }
  managed_env_vars = merge(local.gateway_env_vars, local.loop_runtime_lambda_env_vars, local.brainstore_burst_reader_api_env_vars, local.brainstore_ecs_reader_api_env_vars, local.brainstore_pools_api_env_vars, var.enable_private_dataplane ? {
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
  quarantine_function_role_arn        = module.iam.quarantine_function_role_arn
  quarantine_lambda_security_group_id = module.services_common.quarantine_lambda_security_group_id
  quarantine_proxy_url                = var.enable_private_dataplane ? null : local.api_ecs_quarantine_proxy_url

  # Networking
  vpc_id                  = local.main_vpc_id
  private_subnet_ids      = local.main_vpc_private_subnet_ids
  task_private_subnet_ids = var.create_vpc && var.vpc_api_task_secondary_cidr != null ? module.main_vpc[0].api_task_private_subnet_ids : []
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

  kms_key_arn             = local.kms_key_arn
  task_execution_role_arn = module.iam.api_ecs_task_execution_role_arn
  ecs_cluster_arn         = module.ecs[0].cluster_arn
  ecs_cluster_name        = module.ecs[0].cluster_name
  task_role_arn           = module.iam.api_handler_role_arn
  task_security_group_id  = module.services_common.api_security_group_id
  custom_tags             = local.all_custom_tags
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
  gateway_alb_arn                       = module.gateway_alb[0].gateway_alb_arn
  gateway_alb_dns_name                  = trimprefix(module.gateway_ecs[0].gateway_url, "http://")
  gateway_cloudfront_ingress_rule_id    = module.gateway_alb[0].gateway_cloudfront_vpc_origin_ingress_rule_id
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

  deployment_name       = var.deployment_name
  vpc_id                = local.main_vpc_id
  kms_key_arn           = local.kms_key_arn
  custom_tags           = local.all_custom_tags
  enable_quarantine_vpc = var.enable_quarantine_vpc
  quarantine_vpc_id     = local.quarantine_vpc_id
}

# create_iam = false is external IAM mode: this call creates no IAM and looks up
# the roles and instance profile that the customer's security team created by
# running modules/iam on its own. The root never passes iam_owner, so the child
# keeps its default, "braintrust". The managed call has empty name overrides and
# no existing_iam references, because the variables reject both when create_iam
# is true.
module "iam" {
  source = "./modules/iam"

  create_iam         = var.create_iam
  override_iam_names = var.override_iam_names
  existing_iam       = var.existing_iam
  region             = data.aws_region.current.region
  account_id         = data.aws_caller_identity.current.account_id

  deployment_name                     = var.deployment_name
  permissions_boundary_arn            = var.permissions_boundary_arn
  custom_tags                         = local.all_custom_tags
  use_deployment_mode_external_eks    = var.use_deployment_mode_external_eks
  enable_quarantine_vpc               = var.enable_quarantine_vpc
  enable_quarantine_pruner            = var.enable_quarantine_pruner
  enable_brainstore_ec2_ssm           = var.enable_brainstore_ec2_ssm
  ecs_backlog_namespace               = local.ecs_backlog_namespace
  enable_brainstore_ecs               = local.enable_brainstore_ecs_fleets || local.enable_brainstore_dedicated_compute
  enable_brainstore_dedicated_compute = local.enable_brainstore_dedicated_compute
  brainstore_enable_export            = var.brainstore_enable_export
  api_ecs_enable_execute_command      = var.api_ecs_enable_execute_command
  internal_observability_enabled      = local.use_internal_observability_secret
  ai_gateway_enable_execute_command   = var.ai_gateway_enable_execute_command

  # Trust, additional policies and export scope for the shared API and Brainstore roles.
  eks_cluster_arn                           = var.existing_eks_cluster_arn
  eks_namespace                             = var.eks_namespace
  enable_eks_pod_identity                   = var.enable_eks_pod_identity
  enable_eks_irsa                           = var.enable_eks_irsa
  override_api_iam_role_trust_policy        = var.override_api_iam_role_trust_policy
  override_brainstore_iam_role_trust_policy = var.override_brainstore_iam_role_trust_policy
  service_additional_policy_arns            = var.service_additional_policy_arns
  brainstore_additional_policy_arns         = var.brainstore_additional_policy_arns
  s3_export_assume_role_arns                = var.s3_export_assume_role_arns

  # Resources the caller supplies.
  kms_key_arn                                = var.kms_key_arn != "" ? var.kms_key_arn : null
  custom_ca_bundle_secret_arn                = var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn               = var.custom_ca_bundle_kms_key_arn
  existing_brainstore_license_key_secret     = var.existing_brainstore_license_key_secret
  existing_brainstore_s3_bucket_arn          = var.existing_brainstore_s3_bucket_arn
  existing_brainstore_s3_bucket_kms_key_arn  = var.existing_brainstore_s3_bucket_kms_key_arn
  database_credentials_kms_key_arn           = local.database_credentials_kms_key_arn
  existing_attachment_s3_bucket_arn          = local.attachment_s3_bucket_arn
  existing_attachment_s3_bucket_kms_key_arn  = local.attachment_s3_bucket_kms_key_arn
  external_attachment_s3_bucket_arns         = var.external_attachment_s3_bucket_arns
  external_attachment_s3_bucket_kms_key_arns = var.external_attachment_s3_bucket_kms_key_arns
  existing_quarantine_vpc_id                 = var.existing_quarantine_vpc_id
  diagnostics_transcript_log_group_name      = var.diagnostics_transcript_log_group_name
  ai_gateway_bedrock_assume_role_arns        = var.ai_gateway_bedrock_assume_role_arns
  ai_gateway_bedrock_inference_profiles      = var.ai_gateway_bedrock_inference_profiles
  braintrust_api_extra_secrets               = var.braintrust_api_extra_secrets
  ai_gateway_extra_secrets                   = var.ai_gateway_extra_secrets
  brainstore_extra_secrets                   = var.brainstore_extra_secrets
  function_secret_keys                       = var.function_secret_keys
  service_token_secret_keys                  = var.service_token_secret_keys
  ai_gateway_usage_signing_key               = var.ai_gateway_usage_signing_key

  existing_internal_observability_api_key_secret_arn = local.use_existing_internal_observability_secret && local.use_internal_observability_secret ? var.existing_internal_observability_api_key_secret.arn : null

  # A standalone run has no created_resources, so the child needs to know when the
  # URL secret is the assembled one and which caller credentials secret to read.
  # That is postgres_connection_override, and also an existing database.
  use_postgres_connection_override = local.use_assembled_database_url
  postgres_connection_override_credentials_secret_arn = (
    var.create_database
    ? try(var.postgres_connection_override.credentials_secret_arn, null)
    : try(var.existing_postgres_connection.credentials_secret_arn, null)
  )

  # Exact ARNs of the KMS key, secrets, buckets and quarantine VPC this module
  # creates. Terraform tracks this object as one value, so every policy that
  # reads it waits for all of them. Keep fleet values out of it, as explained
  # below. database_secret_arn is the caller secret when postgres_connection_override
  # or an existing database sets one, and the module secret otherwise.
  created_resources = {
    kms_key_arn                               = var.kms_key_arn == "" ? module.kms[0].key_arn : null
    database_secret_arn                       = local.postgres_credentials_secret_arn
    database_url_secret_arn                   = local.database_url_secret_arn
    function_tools_secret_arn                 = module.services_common.function_tools_secret_arn
    redis_url_secret_arn                      = module.redis.redis_url_secret_arn
    brainstore_license_key_secret_arn         = local.create_brainstore_license_secret ? aws_secretsmanager_secret.brainstore_license_key[0].arn : null
    internal_observability_api_key_secret_arn = local.create_internal_observability_secret ? local.internal_observability_api_key_secret_arn : ""
    brainstore_s3_bucket_arn                  = var.create_brainstore_s3_bucket ? module.storage.brainstore_bucket_arn : null
    code_bundle_s3_bucket_arn                 = module.storage.code_bundle_bucket_arn
    lambda_responses_s3_bucket_arn            = module.storage.lambda_responses_bucket_arn
    quarantine_vpc_id                         = local.create_quarantine_vpc ? module.quarantine_vpc[0].vpc_id : null
  }

  # Only the Brainstore waiter policy reads these two. Keeping fleet values out
  # of created_resources prevents a cycle: one forms when the fleets consume a
  # role or profile output that waits on a policy reading fleet values. The
  # database reads the monitoring role output and the fleets read the database
  # port, so the monitoring policy must not wait for the fleets.
  brainstore_asg_names                = local.create_brainstore_ec2 ? [for fleet in module.brainstore[0].deployment_fleets : fleet.asg_name] : []
  brainstore_deployment_log_group_arn = !var.use_deployment_mode_external_eks ? module.brainstore_deployment[0].waiter_log_group_arn : null
}

# Stores the create_iam value this stack first applied with, and checks it on
# every later plan. ignore_changes keeps the planned output equal to the stored
# value, so the postcondition compares the first applied value with the current
# one, and a change in either direction fails at plan time. A flip to false would
# plan to destroy every role the stack created, and a flip to true would try to
# create roles that security already owns. A precondition can't read self, and
# without ignore_changes the planned output would be the new value, which is why
# this is a postcondition on an ignored input.
#
# Destroy plans don't evaluate it, so a plain terraform destroy works. It lives at
# the root, not in modules/iam, because it describes this stack and must not exist
# in security's own state. It can't stop a manual state edit, -replace or taint on
# the marker, a -target run that skips it, or a stale saved plan. See
# docs/customer-managed-iam.md.
resource "terraform_data" "iam_ownership_mode" {
  input = var.create_iam

  # Created only after every role and profile this stack creates or looks up
  # exists, so a failed IAM apply leaves no marker and the corrected create_iam can
  # still plan. The list names each role and profile ARN output, not the whole
  # module. On a managed stack those outputs wait for more than the roles: the waiter
  # policy reads the Brainstore ASG names and the waiter log group, and created_resources
  # carries the KMS key, buckets and secrets, so the marker also waits for the database,
  # the Brainstore ASGs, the waiter log group and the KMS key. The default role has no
  # output, so the marker doesn't wait for it. Nothing depends on the marker, so this
  # can't form a cycle. Add each new role output here. The graph check in
  # scripts/check-iam-dependencies fails when one is missing.
  depends_on = [
    module.iam.api_ecs_task_execution_role_arn,
    module.iam.api_handler_role_arn,
    module.iam.automation_cron_role_arn,
    module.iam.automation_cron_schedule_role_arn,
    module.iam.billing_cron_role_arn,
    module.iam.billing_cron_schedule_role_arn,
    module.iam.brainstore_deployment_waiter_role_arn,
    module.iam.brainstore_instance_profile_arn,
    module.iam.brainstore_role_arn,
    module.iam.catchup_etl_role_arn,
    module.iam.catchup_etl_schedule_role_arn,
    module.iam.db_monitoring_role_arn,
    module.iam.gateway_task_execution_role_arn,
    module.iam.gateway_task_role_arn,
    module.iam.migrate_database_role_arn,
    module.iam.quarantine_function_role_arn,
    module.iam.quarantine_pruner_role_arn,
    module.iam.quarantine_pruner_schedule_role_arn,
    module.iam.quarantine_warmup_role_arn,
  ]

  lifecycle {
    ignore_changes = [input]

    postcondition {
      condition     = self.output == var.create_iam
      error_message = "create_iam can't change on a stack that has already applied this module. See MIGRATION_V8.md."
    }
  }
}

# Cross-input checks for external IAM mode that can't be variable validations. A
# validation on create_iam that reads another input makes create_iam depend on
# whatever produces that input, and modules/iam reads create_iam. When the caller
# creates that input in the same apply, every external role lookup then waits for
# it and runs at apply, with its checks. Nothing depends on this resource, so its
# preconditions defer nothing. The run
# reads_external_roles_at_plan_with_caller_created_inputs and
# scripts/check-external-mode-plan fail if a lookup moves to apply.
#
# Don't add a validation that reads an input a caller can create in the same apply
# to any input that modules/iam's lookups read, or that one of their validations
# reads, such as create_iam or enable_private_dataplane. Put the check here. The
# tradeoff is that a condition unknown at plan fails at apply, after the changes
# that don't wait for this resource, and a -target run that skips it skips the check.
resource "terraform_data" "external_iam_requirements" {
  count = var.create_iam ? 0 : 1

  lifecycle {
    precondition {
      condition     = !var.enable_quarantine_vpc || var.existing_quarantine_vpc_id != null
      error_message = "create_iam = false doesn't support a managed quarantine VPC. Set existing_quarantine_vpc_id and the three existing quarantine private subnet IDs."
    }
    precondition {
      condition     = !(var.main_vpc_flow_log.enabled || var.quarantine_vpc_flow_log.enabled)
      error_message = "create_iam = false doesn't support module-managed Flow Logs. S3 delivery needs the bucket policy before the flow log exists."
    }
    precondition {
      condition     = !var.enable_brainstore_burst_readers
      error_message = "create_iam = false doesn't support enable_brainstore_burst_readers. Brainstore on ECS creates its own IAM and needs ECS trust on the Brainstore role."
    }
    precondition {
      condition     = !var.enable_brainstore_ecs_readers && !var.enable_brainstore_ecs_fast_readers
      error_message = "create_iam = false doesn't support enable_brainstore_ecs_readers or enable_brainstore_ecs_fast_readers. Brainstore on ECS creates its own IAM and needs ECS trust on the Brainstore role."
    }
    precondition {
      condition     = !var.enable_brainstore_dedicated_compute
      error_message = "create_iam = false doesn't support enable_brainstore_dedicated_compute. Brainstore on ECS creates its own IAM and needs ECS trust on the Brainstore role."
    }
  }
}

# Cross-input checks for private mode that can't be variable validations, for the
# same reason as above: modules/iam reads enable_private_dataplane, and the ALB
# certificate, CloudFront certificate or WAF ACL are often created in the same apply.
resource "terraform_data" "private_dataplane_requirements" {
  count = var.enable_private_dataplane ? 1 : 0

  lifecycle {
    precondition {
      condition = (
        try(trimspace(var.braintrust_api_alb_custom_domain) != "", false) &&
        try(trimspace(var.braintrust_api_alb_certificate_arn) != "", false)
      )
      error_message = "Private mode requires braintrust_api_alb_custom_domain and braintrust_api_alb_certificate_arn."
    }
    precondition {
      condition     = var.quarantine_proxy_url == null
      error_message = "quarantine_proxy_url must be null in private mode. Private mode uses create_quarantine_api_access for the API endpoint."
    }
    precondition {
      condition     = var.custom_domain == null && var.custom_certificate_arn == null && var.waf_acl_id == null
      error_message = "Private mode does not support CloudFront domain, certificate, or WAF inputs. Private mode requires the API ALB domain and certificate inputs."
    }
  }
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
  extra_env_vars                                = merge(local.brainstore_attachment_env_vars, var.brainstore_extra_env_vars)
  extra_secrets                                 = var.brainstore_extra_secrets
  extra_env_vars_writer                         = merge(local.brainstore_attachment_env_vars, var.brainstore_extra_env_vars_writer)
  ecs_backlog_namespace                         = local.ecs_backlog_namespace
  writer_backlog_autoscaling                    = var.brainstore_writer_backlog_autoscaling
  writer_instance_count                         = var.brainstore_writer_instance_count
  writer_instance_type                          = var.brainstore_writer_instance_type
  automation_writer_instance_count              = var.brainstore_automation_writer_instance_count
  automation_writer_min_capacity                = var.brainstore_automation_writer_min_capacity
  automation_writer_max_capacity                = var.brainstore_automation_writer_max_capacity
  automation_writer_target_cpu_utilization      = var.brainstore_automation_writer_target_cpu_utilization
  automation_writer_target_memory_utilization   = var.brainstore_automation_writer_target_memory_utilization
  automation_writer_queue_autoscaling           = var.brainstore_automation_writer_queue_autoscaling
  automation_writer_instance_type               = var.brainstore_automation_writer_instance_type
  extra_env_vars_automation_writer              = merge(local.brainstore_attachment_env_vars, var.brainstore_extra_env_vars_automation_writer)
  cache_file_size_automation_writer             = var.brainstore_cache_file_size_automation_writer
  fast_reader_instance_count                    = var.brainstore_fast_reader_instance_count
  fast_reader_instance_type                     = var.brainstore_fast_reader_instance_type
  extra_env_vars_fast_reader                    = merge(local.brainstore_attachment_env_vars, var.brainstore_extra_env_vars_fast_reader)
  cache_file_size_fast_reader                   = var.brainstore_cache_file_size_fast_reader
  braintrust_api_url                            = local.internal_api_url
  ai_proxy_url_ssm_parameter                    = local.brainstore_ai_proxy_url_ssm_parameter
  monitoring_telemetry                          = var.monitoring_telemetry
  database_host                                 = local.postgres_host
  database_port                                 = local.postgres_port
  database_secret_arn                           = local.postgres_credentials_secret_arn
  function_secret_arn                           = local.function_secret_arn
  service_token_secret_arn                      = local.service_token_secret_arn
  custom_ca_bundle_secret_arn                   = var.custom_ca_bundle_secret_arn
  brainstore_s3_bucket_arn                      = module.storage.brainstore_bucket_arn
  lambda_responses_s3_bucket_arn                = module.storage.lambda_responses_bucket_arn
  code_bundle_s3_bucket_arn                     = module.storage.code_bundle_bucket_arn
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_enabled                = local.use_internal_observability_secret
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
  instance_profile_arn       = module.iam.brainstore_instance_profile_arn
  custom_tags                = local.all_custom_tags
  custom_post_install_script = var.brainstore_custom_post_install_script
  cache_file_size_reader     = var.brainstore_cache_file_size_reader
  cache_file_size_writer     = var.brainstore_cache_file_size_writer
  locks_s3_path              = var.brainstore_locks_s3_path
}

module "brainstore_burst_readers" {
  source = "./modules/brainstore-ecs"
  count  = local.enable_brainstore_burst_readers ? 1 : 0

  deployment_name          = var.deployment_name
  ecs_backlog_namespace    = local.ecs_backlog_namespace
  fleet_name               = "burst"
  role                     = "reader"
  kms_key_arn              = local.kms_key_arn
  permissions_boundary_arn = var.permissions_boundary_arn
  # The name comes from the ARN output so that the host instance profile waits for
  # the role's policies, including the ECS container instance attachment. The
  # role_names output carries no readiness edge.
  brainstore_iam_role_name = regex("[^/]+$", module.iam.brainstore_role_arn)
  brainstore_iam_role_arn  = module.iam.brainstore_role_arn

  ecs_cluster_name = module.ecs[0].cluster_name
  ecs_cluster_arn  = module.ecs[0].capacity_provider_cluster_arn

  vpc_id             = local.main_vpc_id
  private_subnet_ids = local.main_vpc_private_subnet_ids
  authorized_security_groups = {
    "API" = module.services_common.api_security_group_id
  }
  brainstore_instance_security_group_id = module.services_common.brainstore_instance_security_group_id

  instance_type        = var.brainstore_burst_reader_instance_type
  min_count            = var.brainstore_burst_reader_min_count
  max_count            = var.brainstore_burst_reader_max_count
  network_mode         = var.brainstore_burst_reader_network_mode
  alb_idle_timeout     = var.brainstore_burst_reader_alb_idle_timeout
  deregistration_delay = var.brainstore_burst_reader_deregistration_delay

  brainstore_version             = local.brainstore_version
  braintrust_api_url             = local.internal_api_url
  monitoring_telemetry           = var.monitoring_telemetry
  skip_pg_for_brainstore_objects = var.skip_pg_for_brainstore_objects
  extra_env_vars                 = merge(local.brainstore_attachment_env_vars, var.brainstore_burst_reader_extra_env_vars)
  extra_secrets                  = var.brainstore_burst_reader_extra_secrets

  brainstore_s3_bucket_arn       = module.storage.brainstore_bucket_arn
  lambda_responses_s3_bucket_arn = module.storage.lambda_responses_bucket_arn
  code_bundle_s3_bucket_arn      = module.storage.code_bundle_bucket_arn
  locks_s3_path                  = var.brainstore_locks_s3_path

  database_url_secret_arn        = local.database_url_secret_arn
  database_url_secret_version_id = local.database_url_secret_version_id
  redis_url_secret_arn           = module.redis.redis_url_secret_arn
  redis_url_secret_version_id    = module.redis.redis_url_secret_version_id
  function_secret_arn            = local.function_secret_arn
  service_token_secret_arn       = local.service_token_secret_arn
  license_key_secret_arn         = local.brainstore_license_key_secret_arn
  license_key_secret_version     = local.brainstore_license_key_secret_version
  license_key_kms_key_arn        = local.brainstore_license_key_kms_key_arn
  custom_ca_bundle_secret_arn    = var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn   = var.custom_ca_bundle_kms_key_arn

  internal_observability_enabled                = local.use_internal_observability_secret
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region

  custom_tags = local.all_custom_tags
}

# ECS counterparts of the Brainstore EC2 readers and fast readers. The hosts
# carry the EC2 fleets' BrainstoreRole tags, which Brainstore reports as its
# role; the ALB and service tags tell the two apart.
module "brainstore_ecs_readers" {
  source = "./modules/brainstore-ecs"
  count  = local.enable_brainstore_ecs_readers ? 1 : 0

  deployment_name          = var.deployment_name
  ecs_backlog_namespace    = local.ecs_backlog_namespace
  fleet_name               = "reader"
  role                     = "reader"
  service_name             = "brainstore-reader"
  role_tag                 = "ReaderEcs"
  host_role_tag            = "Reader"
  kms_key_arn              = local.kms_key_arn
  permissions_boundary_arn = var.permissions_boundary_arn
  # See brainstore_burst_readers.
  brainstore_iam_role_name = regex("[^/]+$", module.iam.brainstore_role_arn)
  brainstore_iam_role_arn  = module.iam.brainstore_role_arn

  ecs_cluster_name = module.ecs[0].cluster_name
  ecs_cluster_arn  = module.ecs[0].capacity_provider_cluster_arn

  vpc_id             = local.main_vpc_id
  private_subnet_ids = local.main_vpc_private_subnet_ids
  authorized_security_groups = {
    "API" = module.services_common.api_security_group_id
  }
  brainstore_instance_security_group_id = module.services_common.brainstore_instance_security_group_id

  instance_type          = var.brainstore_ecs_reader_instance_type
  min_count              = var.brainstore_ecs_reader_min_count
  max_count              = var.brainstore_ecs_reader_max_count
  cpu_target_utilization = var.brainstore_ecs_reader_cpu_target_utilization
  network_mode           = "host"
  alb_idle_timeout       = var.brainstore_ecs_reader_alb_idle_timeout
  deregistration_delay   = var.brainstore_ecs_reader_deregistration_delay

  brainstore_version             = local.brainstore_version
  braintrust_api_url             = local.internal_api_url
  monitoring_telemetry           = var.monitoring_telemetry
  skip_pg_for_brainstore_objects = var.skip_pg_for_brainstore_objects
  extra_env_vars                 = merge(local.brainstore_attachment_env_vars, var.brainstore_ecs_reader_extra_env_vars)
  extra_secrets                  = var.brainstore_ecs_reader_extra_secrets

  brainstore_s3_bucket_arn       = module.storage.brainstore_bucket_arn
  lambda_responses_s3_bucket_arn = module.storage.lambda_responses_bucket_arn
  code_bundle_s3_bucket_arn      = module.storage.code_bundle_bucket_arn
  locks_s3_path                  = var.brainstore_locks_s3_path

  database_url_secret_arn        = local.database_url_secret_arn
  database_url_secret_version_id = local.database_url_secret_version_id
  redis_url_secret_arn           = module.redis.redis_url_secret_arn
  redis_url_secret_version_id    = module.redis.redis_url_secret_version_id
  function_secret_arn            = local.function_secret_arn
  service_token_secret_arn       = local.service_token_secret_arn
  license_key_secret_arn         = local.brainstore_license_key_secret_arn
  license_key_secret_version     = local.brainstore_license_key_secret_version
  license_key_kms_key_arn        = local.brainstore_license_key_kms_key_arn
  custom_ca_bundle_secret_arn    = var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn   = var.custom_ca_bundle_kms_key_arn

  internal_observability_enabled                = local.create_internal_observability_secret
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region

  custom_tags = local.all_custom_tags
}

module "brainstore_ecs_fast_readers" {
  source = "./modules/brainstore-ecs"
  count  = local.enable_brainstore_ecs_fast_readers ? 1 : 0

  deployment_name          = var.deployment_name
  ecs_backlog_namespace    = local.ecs_backlog_namespace
  fleet_name               = "fast"
  role                     = "fast_reader"
  service_name             = "brainstore-fast-reader"
  role_tag                 = "FastReaderEcs"
  host_role_tag            = "FastReader"
  kms_key_arn              = local.kms_key_arn
  permissions_boundary_arn = var.permissions_boundary_arn
  # See brainstore_burst_readers.
  brainstore_iam_role_name = regex("[^/]+$", module.iam.brainstore_role_arn)
  brainstore_iam_role_arn  = module.iam.brainstore_role_arn

  ecs_cluster_name = module.ecs[0].cluster_name
  ecs_cluster_arn  = module.ecs[0].capacity_provider_cluster_arn

  vpc_id             = local.main_vpc_id
  private_subnet_ids = local.main_vpc_private_subnet_ids
  authorized_security_groups = {
    "API" = module.services_common.api_security_group_id
  }
  brainstore_instance_security_group_id = module.services_common.brainstore_instance_security_group_id

  instance_type          = var.brainstore_ecs_fast_reader_instance_type
  min_count              = var.brainstore_ecs_fast_reader_min_count
  max_count              = var.brainstore_ecs_fast_reader_max_count
  cpu_target_utilization = var.brainstore_ecs_fast_reader_cpu_target_utilization
  network_mode           = "host"
  alb_idle_timeout       = var.brainstore_ecs_fast_reader_alb_idle_timeout
  deregistration_delay   = var.brainstore_ecs_fast_reader_deregistration_delay

  brainstore_version             = local.brainstore_version
  braintrust_api_url             = local.internal_api_url
  monitoring_telemetry           = var.monitoring_telemetry
  skip_pg_for_brainstore_objects = var.skip_pg_for_brainstore_objects
  extra_env_vars                 = merge(local.brainstore_attachment_env_vars, var.brainstore_ecs_fast_reader_extra_env_vars)
  extra_secrets                  = var.brainstore_ecs_fast_reader_extra_secrets

  brainstore_s3_bucket_arn       = module.storage.brainstore_bucket_arn
  lambda_responses_s3_bucket_arn = module.storage.lambda_responses_bucket_arn
  code_bundle_s3_bucket_arn      = module.storage.code_bundle_bucket_arn
  locks_s3_path                  = var.brainstore_locks_s3_path

  database_url_secret_arn        = local.database_url_secret_arn
  database_url_secret_version_id = local.database_url_secret_version_id
  redis_url_secret_arn           = module.redis.redis_url_secret_arn
  redis_url_secret_version_id    = module.redis.redis_url_secret_version_id
  function_secret_arn            = local.function_secret_arn
  service_token_secret_arn       = local.service_token_secret_arn
  license_key_secret_arn         = local.brainstore_license_key_secret_arn
  license_key_secret_version     = local.brainstore_license_key_secret_version
  license_key_kms_key_arn        = local.brainstore_license_key_kms_key_arn
  custom_ca_bundle_secret_arn    = var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn   = var.custom_ca_bundle_kms_key_arn

  internal_observability_enabled                = local.create_internal_observability_secret
  internal_observability_api_key_secret_arn     = local.internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_version = local.internal_observability_api_key_secret_version
  internal_observability_env_name               = var.internal_observability_env_name
  internal_observability_region                 = var.internal_observability_region

  custom_tags = local.all_custom_tags
}

# Teardown: the API creates each pool's ECS service (brainstore-reader-*),
# bstr-* target group and listener rule outside Terraform. Turning the flag off
# or destroying the deployment fails while pool services remain: AWS won't
# delete a capacity provider a service uses, or a cluster with services. Delete
# the pools through the API first. If that isn't possible, delete the services
# in the <deployment>-dedicated-pools cluster with
# `aws ecs delete-service --force`, then delete the bstr-* target groups the
# ALB teardown leaves behind.
module "brainstore_pools" {
  source = "./modules/brainstore-pools"
  count  = local.enable_brainstore_dedicated_compute ? 1 : 0

  deployment_name          = var.deployment_name
  kms_key_arn              = local.kms_key_arn
  permissions_boundary_arn = var.permissions_boundary_arn
  ecs_backlog_namespace    = local.ecs_backlog_namespace
  max_instances_per_size   = var.brainstore_dedicated_compute_max_instances_per_size
  benchmark_runner_image   = var.brainstore_benchmark_runner_image
  alb_count                = var.brainstore_dedicated_compute_alb_count
  # The name comes from the ARN output so that the host instance profile waits for
  # the role's policies, including the ECS container instance attachment. The
  # role_names output carries no readiness edge.
  brainstore_iam_role_name = regex("[^/]+$", module.iam.brainstore_role_arn)
  brainstore_iam_role_arn  = module.iam.brainstore_role_arn

  vpc_id             = local.main_vpc_id
  private_subnet_ids = local.main_vpc_private_subnet_ids
  authorized_security_groups = {
    "API" = module.services_common.api_security_group_id
  }
  brainstore_instance_security_group_id = module.services_common.brainstore_instance_security_group_id

  brainstore_version             = local.brainstore_version
  braintrust_api_url             = local.internal_api_url
  monitoring_telemetry           = var.monitoring_telemetry
  skip_pg_for_brainstore_objects = var.skip_pg_for_brainstore_objects
  extra_env_vars                 = merge(local.brainstore_attachment_env_vars, var.brainstore_extra_env_vars)
  extra_secrets                  = var.brainstore_extra_secrets

  brainstore_s3_bucket_arn       = module.storage.brainstore_bucket_arn
  lambda_responses_s3_bucket_arn = module.storage.lambda_responses_bucket_arn
  code_bundle_s3_bucket_arn      = module.storage.code_bundle_bucket_arn
  locks_s3_path                  = var.brainstore_locks_s3_path

  database_url_secret_arn        = local.database_url_secret_arn
  database_url_secret_version_id = local.database_url_secret_version_id
  redis_url_secret_arn           = module.redis.redis_url_secret_arn
  redis_url_secret_version_id    = module.redis.redis_url_secret_version_id
  function_secret_arn            = local.function_secret_arn
  service_token_secret_arn       = local.service_token_secret_arn
  license_key_secret_arn         = local.brainstore_license_key_secret_arn
  license_key_secret_version     = local.brainstore_license_key_secret_version
  license_key_kms_key_arn        = local.brainstore_license_key_kms_key_arn
  custom_ca_bundle_secret_arn    = var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn   = var.custom_ca_bundle_kms_key_arn

  # Pool Lambdas
  version_tag              = local.api_version_tag
  lambda_security_group_id = module.services_common.api_security_group_id
  database_migration_id    = module.services[0].database_migration_id
  postgres_username        = local.postgres_username
  postgres_password        = local.postgres_password
  postgres_host            = local.postgres_host
  postgres_port            = local.postgres_port
  service_token_secret_key = local.service_token_secret_key

  custom_tags = local.all_custom_tags
}
