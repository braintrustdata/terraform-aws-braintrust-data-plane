data "aws_region" "current" {}
data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

locals {
  # The source modules disagree on whether a caller's BraintrustDeploymentName
  # tag can override the deployment name. Each role keeps its source module's
  # merge order, so moving it into this module doesn't change its tags.
  common_tags                      = merge({ BraintrustDeploymentName = var.deployment_name }, var.custom_tags)
  common_tags_deployment_name_wins = merge(var.custom_tags, { BraintrustDeploymentName = var.deployment_name })

  # Marks IAM this module owns. Merged last so callers can't override it. Each
  # variant keeps the merge order of the tags it extends.
  iam_tags                      = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })
  iam_tags_deployment_name_wins = merge(local.common_tags_deployment_name_wins, { BraintrustIAMOwner = "braintrust" })

  # Role names are defined once, here. A managed role takes its name from this
  # map, and role_names exposes it to anything that has to look a role up.
  role_names = {
    db_monitoring                = "${var.deployment_name}-db-monitoring"
    brainstore_deployment_waiter = "${var.deployment_name}-brainstore-deployment"
    api_ecs_task_execution       = "${var.deployment_name}-api-ecs-task-exec"
    gateway_task_execution       = "${var.deployment_name}-gateway-task-exec"
    gateway_task                 = "${var.deployment_name}-gateway-task"
    api_handler                  = "${var.deployment_name}-APIHandlerRole"
    brainstore                   = "${var.deployment_name}-brainstore-ec2-role"
    quarantine_invoke            = "${var.deployment_name}-QuarantineInvokeRole"
    quarantine_function          = "${var.deployment_name}-QuarantineFunctionRole"
    automation_cron              = "${var.deployment_name}-AutomationCronRole"
    billing_cron                 = "${var.deployment_name}-BillingCronRole"
    catchup_etl                  = "${var.deployment_name}-CatchupETLRole"
    migrate_database             = "${var.deployment_name}-MigrateDatabaseFunctionRole"
    quarantine_pruner            = "${var.deployment_name}-QuarantinePrunerRole"
    quarantine_warmup            = "${var.deployment_name}-QuarantineWarmupRole"
    default                      = "${var.deployment_name}-DefaultRole"
    automation_cron_schedule     = "${var.deployment_name}-AutomationCronScheduleRole"
    billing_cron_schedule        = "${var.deployment_name}-BillingCronScheduleRole"
    catchup_etl_schedule         = "${var.deployment_name}-CatchupETLScheduleRole"
    quarantine_pruner_schedule   = "${var.deployment_name}-QuarantinePrunerScheduleRole"
  }

  # The same, for instance profiles.
  instance_profile_names = {
    brainstore = "${var.deployment_name}-brainstore-instance-profile"
  }

  # Built from the function names in modules/services, so the Scheduler invoke
  # policies don't wait for the functions, which wait for their execution roles.
  # This ends at the deployment name, and callers add "-<Function>". The services
  # module's lambda_function_arn_base ends at "function:" instead.
  lambda_function_arn_prefix = "arn:${data.aws_partition.current.partition}:lambda:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:function:${var.deployment_name}"

  # Derived from the raw root inputs the way the root module derives its
  # create_ecs_api, create_ai_gateway and create_brainstore_ec2 locals. The
  # waiter and Lambda gates match the count on the root's brainstore_deployment
  # and services modules.
  create_ecs_api                      = !var.use_deployment_mode_external_eks
  create_ai_gateway                   = !var.use_deployment_mode_external_eks
  create_brainstore_ec2               = !var.use_deployment_mode_external_eks
  create_brainstore_deployment_waiter = !var.use_deployment_mode_external_eks
  create_lambda_services              = !var.use_deployment_mode_external_eks

  # A caller-supplied resource wins over the one the root module created.
  kms_key_arn                        = var.kms_key_arn != null ? var.kms_key_arn : var.created_resources.kms_key_arn
  brainstore_license_key_secret_arn  = var.existing_brainstore_license_key_secret != null ? var.existing_brainstore_license_key_secret.arn : var.created_resources.brainstore_license_key_secret_arn
  brainstore_license_key_kms_key_arn = var.existing_brainstore_license_key_secret != null ? var.existing_brainstore_license_key_secret.kms_key_arn : null
  brainstore_s3_bucket_arn           = var.existing_brainstore_s3_bucket_arn != null ? var.existing_brainstore_s3_bucket_arn : var.created_resources.brainstore_s3_bucket_arn
  quarantine_vpc_id                  = var.existing_quarantine_vpc_id != null ? var.existing_quarantine_vpc_id : var.created_resources.quarantine_vpc_id

  # Strip optional :json-key:version-stage:version-id so IAM Resource is the secret ARN.
  braintrust_api_extra_secret_arns = [
    for s in var.braintrust_api_extra_secrets : regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom)
  ]
  ai_gateway_extra_secret_arns = [
    for s in var.ai_gateway_extra_secrets : regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom)
  ]

  # OIDC issuer URL for the EKS cluster, for the IRSA trust on the shared API and Brainstore roles.
  eks_oidc_issuer_url = var.eks_cluster_arn != null && var.enable_eks_irsa ? data.aws_eks_cluster.cluster[0].identity[0].oidc[0].issuer : null
}

data "aws_eks_cluster" "cluster" {
  count = var.eks_cluster_arn != null && var.enable_eks_irsa ? 1 : 0
  name  = split("/", var.eks_cluster_arn)[1]
}

data "aws_iam_policy_document" "ecs_task_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}
