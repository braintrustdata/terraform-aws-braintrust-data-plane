output "main_vpc_id" {
  value       = local.main_vpc_id
  description = "ID of the main VPC that contains the Braintrust resources"
}

output "quarantine_vpc_id" {
  value       = local.quarantine_vpc_id
  description = "ID of the quarantine VPC that user functions run inside of."
}

output "main_vpc_cidr" {
  value       = var.create_vpc ? module.main_vpc[0].vpc_cidr : null
  description = "CIDR block of the main VPC"
}

output "main_vpc_public_subnet_1_id" {
  value       = local.main_vpc_public_subnet_1_id
  description = "ID of the public subnet in the main VPC"
}

output "main_vpc_private_subnet_1_id" {
  value       = local.main_vpc_private_subnet_1_id
  description = "ID of the first private subnet in the main VPC"
}

output "main_vpc_private_subnet_2_id" {
  value       = local.main_vpc_private_subnet_2_id
  description = "ID of the second private subnet in the main VPC"
}

output "main_vpc_private_subnet_3_id" {
  value       = local.main_vpc_private_subnet_3_id
  description = "ID of the third private subnet in the main VPC"
}

output "main_vpc_public_route_table_id" {
  value       = var.create_vpc ? module.main_vpc[0].public_route_table_id : null
  description = "ID of the public route table in the main VPC (null when using existing VPC)"
}

output "main_vpc_private_route_table_id" {
  value       = var.create_vpc ? module.main_vpc[0].private_route_table_id : null
  description = "ID of the private route table in the main VPC (null when using existing VPC)"
}

output "quarantine_gateway_privatelink_service_name" {
  value       = local.create_quarantine_gateway_privatelink ? aws_vpc_endpoint_service.gateway_quarantine[0].service_name : null
  description = "VPC endpoint service for quarantine PrivateLink. Targets the API ALB in private mode and the gateway ALB in public mode. Null without PrivateLink."
}

output "quarantine_gateway_privatelink_endpoint_dns_name" {
  value       = local.create_quarantine_gateway_privatelink ? aws_vpc_endpoint.quarantine_gateway[0].dns_entry[0].dns_name : null
  description = "DNS name of the quarantine PrivateLink endpoint. Private mode uses the API ALB. Null without PrivateLink."
}

output "main_vpc_flow_log_s3_bucket_arn" {
  value       = one(module.main_vpc[*].flow_log_s3_bucket_arn)
  description = "ARN of the module-managed S3 bucket for main VPC Flow Logs (null unless the module created one)"
}

output "main_vpc_flow_log_cloudwatch_log_group_arn" {
  value       = one(module.main_vpc[*].flow_log_cloudwatch_log_group_arn)
  description = "ARN of the module-managed CloudWatch log group for main VPC Flow Logs (null unless the module created one)"
}

output "quarantine_vpc_flow_log_s3_bucket_arn" {
  value       = one(module.quarantine_vpc[*].flow_log_s3_bucket_arn)
  description = "ARN of the module-managed S3 bucket for quarantine VPC Flow Logs (null unless the module created one)"
}

output "quarantine_vpc_flow_log_cloudwatch_log_group_arn" {
  value       = one(module.quarantine_vpc[*].flow_log_cloudwatch_log_group_arn)
  description = "ARN of the module-managed CloudWatch log group for quarantine VPC Flow Logs (null unless the module created one)"
}

output "brainstore_security_group_id" {
  value       = module.services_common.brainstore_instance_security_group_id
  description = "ID of the security group for the Brainstore instances"
}

output "brainstore_s3_bucket_name" {
  value       = module.storage.brainstore_bucket_id
  description = "Name of the Brainstore S3 bucket (module-owned or caller-provided)"
}

output "brainstore_s3_bucket_arn" {
  value       = module.storage.brainstore_bucket_arn
  description = "ARN of the Brainstore S3 bucket (module-owned or caller-provided)"
}

output "code_bundle_s3_bucket_name" {
  value       = module.storage.code_bundle_bucket_id
  description = "Name of the code bundle S3 bucket"
}

output "lambda_responses_s3_bucket_name" {
  value       = module.storage.lambda_responses_bucket_id
  description = "Name of the lambda responses S3 bucket"
}

output "attachment_s3_bucket_name" {
  value       = local.attachment_s3_bucket_name
  description = "Name of the caller-provided attachment S3 bucket, or null when the feature is disabled"
}

output "attachment_s3_bucket_arn" {
  value       = local.attachment_s3_bucket_arn
  description = "ARN of the caller-provided attachment S3 bucket, or null when the feature is disabled"
}

output "rds_security_group_id" {
  value       = module.database.rds_security_group_id
  description = "ID of the security group for the RDS instance"
}

output "redis_security_group_id" {
  value       = module.redis.redis_security_group_id
  description = "ID of the security group for the Elasticache instance"
}

output "lambda_security_group_id" {
  value       = !var.use_deployment_mode_external_eks ? module.services[0].lambda_security_group_id : null
  description = "ID of the security group for the Lambda functions"
}

output "api_security_group_id" {
  value       = module.services_common.api_security_group_id
  description = "ID of the security group for the API handler"
}

output "ecs_cluster_arn" {
  value       = local.create_ecs_api ? module.ecs[0].cluster_arn : null
  description = "ARN of the ECS cluster used for ECS services"
}

output "gateway_service_name" {
  value       = local.create_ai_gateway ? module.gateway_ecs[0].service_name : null
  description = "Name of the ECS gateway service"
}

output "gateway_alb_dns_name" {
  value       = local.create_ai_gateway ? module.gateway_alb[0].gateway_alb_dns_name : null
  description = "Internal DNS name of the private gateway ALB"
}

output "gateway_alb_arn" {
  value       = local.create_ai_gateway ? module.gateway_alb[0].gateway_alb_arn : null
  description = "ARN of the private gateway ALB"
}

output "gateway_alb_subnet_ids" {
  value       = local.create_ai_gateway ? module.gateway_alb[0].gateway_alb_subnet_ids : null
  description = "Subnet IDs attached to the private gateway ALB."
}

output "gateway_target_group_arn" {
  value       = local.create_ai_gateway ? module.gateway_alb[0].gateway_target_group_arn : null
  description = "ARN of the gateway ALB target group"
}

output "gateway_url" {
  value       = local.create_ai_gateway ? module.gateway_ecs[0].gateway_url : null
  description = "Private in-VPC gateway URL, also set as GATEWAY_URL on API ECS. Null in external EKS mode."
}

output "gateway_task_security_group_id" {
  value       = local.create_ai_gateway ? module.gateway_ecs[0].task_security_group_id : null
  description = "ID of the security group for ECS gateway tasks"
}

output "api_ecs_service_name" {
  value       = local.create_ecs_api ? module.api_ecs[0].service_name : null
  description = "Name of the ECS API service"
}

output "api_ecs_alb_arn" {
  value       = local.create_ecs_api ? module.api_ecs[0].alb_arn : null
  description = "ARN of the private API ECS ALB"
}

output "api_ecs_target_group_arn" {
  value       = local.create_ecs_api ? module.api_ecs[0].target_group_arn : null
  description = "ARN of the API ECS ALB target group"
}

output "api_ecs_alb_security_group_id" {
  value       = local.create_ecs_api ? module.api_ecs[0].alb_security_group_id : null
  description = "ID of the security group attached to the private API ECS ALB"
}

output "api_ecs_http_url" {
  value       = local.create_ecs_api ? module.api_ecs[0].http_url : null
  description = "URL of the private API ECS ALB (https://<custom domain> when a certificate and custom domain are provided, otherwise http://<ALB DNS name>)"
}

output "api_ecs_internal_url" {
  value       = local.create_ecs_api ? module.api_ecs[0].internal_url : null
  description = "Internal API URL for service callbacks. Null when private mode is disabled."
}

output "quarantine_proxy_url" {
  value       = local.create_ecs_api ? local.api_ecs_quarantine_proxy_url : null
  description = "Effective QUARANTINE_PROXY_URL on API ECS. Public mode: quarantine_proxy_url override, module-created PrivateLink endpoint /v1/proxy, otherwise the CloudFront /v1/proxy URL (served by the private gateway). Private mode derives the proxy URL from the API endpoint when create_quarantine_api_access is true, otherwise null. Null when API ECS is not created."
}

output "api_ecs_task_security_group_id" {
  value       = local.create_ecs_api ? module.api_ecs[0].task_security_group_id : null
  description = "ID of the security group for API ECS tasks"
}

output "loop_runtime_url" {
  value       = local.create_loop_runtime ? module.loop_runtime_alb[0].loop_runtime_url : null
  description = "Private in-VPC URL of the Loop runtime ALB"
}

output "loop_runtime_ai_proxy_url" {
  value       = local.create_loop_runtime ? local.loop_runtime_ai_proxy_url : null
  description = "LOOP_RUNTIME_AI_PROXY_URL on Loop ECS (private gateway /v1/proxy)"
}

output "loop_runtime_sandbox_egress_gateway_dns_name" {
  value       = local.create_loop_runtime ? (var.enable_sandbox_service ? module.sandbox_service[0].egress_gateway_dns_name : module.loop_runtime_sandbox_aws_microvm[0].egress_gateway_dns_name) : null
  description = "Private DNS name of the selected Loop sandbox forward-proxy endpoint."
}

output "loop_runtime_microvm_image_arn" {
  value       = local.create_loop_runtime_microvm ? module.loop_runtime_sandbox_aws_microvm[0].image_arn : null
  description = "Legacy Lambda sandbox image ARN. Null when Loop is disabled or the Lambda sandbox infrastructure has been removed."
}

output "postgres_database_identifier" {
  value       = module.database.postgres_database_identifier
  description = "Identifier of the main Braintrust Postgres database"
}

output "postgres_database_arn" {
  value       = module.database.postgres_database_arn
  description = "ARN of the main Braintrust Postgres database"
}

output "postgres_database_secret_arn" {
  value       = module.database.postgres_database_secret_arn
  description = "ARN of the secret containing the main Postgres database credentials"
}

output "redis_arn" {
  value       = module.redis.redis_arn
  description = "ARN of the Redis instance"
}

output "api_url" {
  value       = var.use_deployment_mode_external_eks ? null : local.api_url
  description = "The primary endpoint for the dataplane API. This is the value that should be entered into the braintrust dashboard under API URL."
}

output "cloudfront_distribution_domain_name" {
  value       = local.create_ingress ? module.ingress[0].cloudfront_distribution_domain_name : null
  description = "The domain name of the cloudfront distribution"
}

output "cloudfront_distribution_arn" {
  value       = local.create_ingress ? module.ingress[0].cloudfront_distribution_arn : null
  description = "The ARN of the cloudfront distribution"
}

output "cloudfront_distribution_hosted_zone_id" {
  value       = local.create_ingress ? module.ingress[0].cloudfront_distribution_hosted_zone_id : null
  description = "The hosted zone ID of the cloudfront distribution"
}

output "monitoring_contract" {
  description = "Versioned resource identifiers and capabilities consumed by terraform-aws-braintrust-data-plane-cloudwatch."
  value = {
    version = 2

    rds = {
      identifier               = module.database.postgres_database_identifier
      allocated_storage_gib    = module.database.postgres_allocated_storage_gib
      provisioned_iops         = module.database.postgres_provisioned_iops
      provisioned_iops_enabled = var.postgres_storage_iops == null ? false : var.postgres_storage_iops > 0
    }

    elasticache = module.redis.monitoring_target

    lambda = {
      enabled   = !var.use_deployment_mode_external_eks
      functions = !var.use_deployment_mode_external_eks ? module.services[0].monitoring_functions : {}
    }

    # Kept for the version-2 contract shape. API Gateway no longer exists.
    api_gateway = {
      enabled = false
      name    = null
      stage   = null
    }

    brainstore = {
      enabled        = !var.use_deployment_mode_external_eks
      s3_bucket_name = module.storage.brainstore_bucket_id
      targets        = !var.use_deployment_mode_external_eks ? module.brainstore[0].monitoring_targets : {}
    }

    cloudfront = {
      enabled         = local.create_ingress
      distribution_id = local.create_ingress ? module.ingress[0].cloudfront_distribution_id : null
    }

    ecs = {
      enabled      = length(module.ecs) > 0
      cluster_name = length(module.ecs) > 0 ? module.ecs[0].cluster_name : null
      services = merge(
        local.create_ecs_api ? {
          for role, target in module.api_ecs[0].monitoring_targets : role => merge(
            target,
            { lb_arn_suffix = module.api_ecs[0].alb_arn_suffix },
          )
        } : {},
        local.create_ai_gateway ? {
          gateway = {
            alarm_group   = "gateway"
            service_name  = module.gateway_ecs[0].service_name
            lb_arn_suffix = module.gateway_alb[0].gateway_alb_arn_suffix
            tg_arn_suffix = module.gateway_alb[0].gateway_target_group_arn_suffix
          }
        } : {},
      )
    }

    cloudwatch = {
      log_groups = merge(
        local.create_ecs_api ? { api-ecs = module.api_ecs[0].cloudwatch_log_groups } : {},
        local.create_ai_gateway ? { gateway = module.gateway_ecs[0].cloudwatch_log_groups } : {},
        local.create_loop_runtime ? { loop-runtime = module.loop_runtime_ecs[0].cloudwatch_log_groups } : {},
        local.create_loop_runtime_microvm ? { loop-runtime-sandbox = { group = module.loop_runtime_sandbox_aws_microvm[0].microvm_log_group_name } } : {},
      )
    }
  }
}

output "kms_key_arn" {
  value       = local.kms_key_arn
  description = "ARN of the KMS key used to encrypt Braintrust resources"
}

output "quarantine_function_role_arn" {
  value       = module.iam.quarantine_function_role_arn
  description = "ARN of the IAM role used by quarantined Lambda functions"
}

output "quarantine_private_subnet_1_id" {
  value       = local.quarantine_vpc_private_subnet_1_id
  description = "ID of the first private subnet in the quarantine VPC"
}

output "quarantine_private_subnet_2_id" {
  value       = local.quarantine_vpc_private_subnet_2_id
  description = "ID of the second private subnet in the quarantine VPC"
}

output "quarantine_private_subnet_3_id" {
  value       = local.quarantine_vpc_private_subnet_3_id
  description = "ID of the third private subnet in the quarantine VPC"
}

output "quarantine_lambda_security_group_id" {
  value       = module.services_common.quarantine_lambda_security_group_id
  description = "ID of the security group for quarantine Lambda functions"
}

output "quarantine_api_url" {
  description = "Private API base URL for quarantine. Null when private quarantine API access is disabled or the deployment is public."
  value       = local.quarantine_api_url
}

output "sandbox_service_endpoint" {
  description = "Private Sandbox Service mTLS discovery URL."
  value       = local.create_sandbox_service ? module.sandbox_service[0].endpoint : null
}

output "sandbox_service_client_tls_secret_arn" {
  description = "Client TLS secret ARN for the private Sandbox Service."
  value       = local.create_sandbox_service ? module.sandbox_service[0].client_tls_secret_arn : null
}

output "sandbox_service_cluster_name" {
  description = "Dedicated private Sandbox Service EKS cluster."
  value       = local.create_sandbox_service ? module.sandbox_service[0].cluster_name : null
}

output "sandbox_service_private_subnet_ids" {
  description = "Dedicated Sandbox Service subnets, empty when disabled."
  value       = local.create_sandbox_service ? module.sandbox_service[0].private_subnet_ids : []
}

output "sandbox_service_checkpoint_store" {
  description = "Sandbox checkpoint URI, null without Sandbox Service."
  value       = local.create_sandbox_service ? "s3://${module.storage.sandbox_filesystems_bucket_id}/sandbox-filesystems" : null
}

output "sandbox_service_worker_security_group_id" {
  description = "Worker security group for caller-managed private endpoint authorizations."
  value       = local.create_sandbox_service ? module.sandbox_service[0].worker_security_group_id : null
}

output "sandbox_service_system_security_group_id" {
  description = "System node and installer security group for caller-managed private endpoint authorizations."
  value       = local.create_sandbox_service ? module.sandbox_service[0].system_security_group_id : null
}

output "eks_application" {
  description = "Infrastructure and Secrets Manager references needed by the EKS application module."
  value = var.eks_cluster == null ? null : {
    cluster_name               = module.eks_cluster[0].name
    namespace                  = local.managed_eks_namespace
    region                     = data.aws_region.current.region
    deployment_name            = var.deployment_name
    vpc_id                     = local.main_vpc_id
    private_subnet_ids         = local.main_vpc_private_subnet_ids
    node_security_group_id     = module.eks_cluster[0].security_group_id
    services_autoscaling_group = module.eks_cluster[0].services_autoscaling_group
    tags                       = local.all_custom_tags

    org_name            = var.braintrust_org_name
    primary_org_name    = var.primary_org_name
    allowed_org_ids     = var.allowed_org_ids
    telemetry           = var.monitoring_telemetry
    app_url             = var.ai_gateway_braintrust_app_url
    whitelisted_origins = var.whitelisted_origins

    brainstore_bucket     = module.storage.brainstore_bucket_id
    response_bucket       = module.storage.lambda_responses_bucket_id
    code_bundle_bucket    = module.storage.code_bundle_bucket_id
    locks_s3_path         = var.brainstore_locks_s3_path
    ephemeral_storage_gib = var.eks_cluster.brainstore.ephemeral_storage_gib
    brainstore_replicas   = var.eks_cluster.brainstore.replicas
    wal_footer_version    = var.brainstore_wal_footer_version
    skip_pg_objects       = var.skip_pg_for_brainstore_objects
    attachment_bucket     = local.attachment_s3_bucket_name

    postgres_secret_arn        = local.database_url_secret_arn
    postgres_secret_version_id = local.database_url_secret_version_id
    redis_secret_arn           = module.redis.redis_url_secret_arn
    redis_secret_version_id    = module.redis.redis_url_secret_version_id
    function_secret_arn        = coalesce(local.function_keyring_secret_arn, module.services_common.function_tools_secret_arn)
    service_token_secret_arn   = coalesce(local.service_token_keyring_secret_arn, module.services_common.function_tools_secret_arn)

    loop_runtime = local.create_eks_loop_ingress ? {
      url                = module.loop_runtime_alb[0].loop_runtime_url
      node_ports         = module.eks_loop_ingress[0].node_ports
      license_secret_arn = local.brainstore_license_key_secret_arn
    } : null

    quarantine = var.enable_quarantine_vpc ? {
      role_arn          = module.iam.quarantine_function_role_arn
      vpc_id            = local.quarantine_vpc_id
      subnet_ids        = local.quarantine_vpc_private_subnet_ids
      security_group_id = module.services_common.quarantine_lambda_security_group_id
      proxy_url         = var.quarantine_proxy_url
    } : null
  }
}
