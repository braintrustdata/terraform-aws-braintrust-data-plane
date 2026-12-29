data "aws_partition" "current" {}

# Policy scopes use the region and account ID that the caller passes in. These
# checks fail a run whose credentials point somewhere else, in both owner modes.
data "aws_region" "current" {
  lifecycle {
    postcondition {
      condition     = self.region == var.region
      error_message = "region is ${var.region}, but this module's AWS provider runs in ${self.region}. Use a provider for the region that the deployment runs in."
    }
  }
}

data "aws_caller_identity" "current" {
  lifecycle {
    # IAM role names are unique regardless of case, so two keys whose names differ
    # only in case collide. This runs on every call, because a standalone run
    # creates the roles and the root's external call looks them up. It sits here
    # because this data source needs no resource of its own to hang a check on.
    precondition {
      condition     = length(local.duplicate_role_names) == 0
      error_message = "Each role needs its own name, and IAM names are unique regardless of case. These names are used more than once: ${join(", ", local.duplicate_role_names)}. Check override_iam_names and existing_iam."
    }

    postcondition {
      condition     = self.account_id == var.account_id
      error_message = "account_id is ${var.account_id}, but this module's AWS provider runs in account ${self.account_id}. Use credentials for the account that the deployment runs in."
    }
  }
}

locals {
  partition = data.aws_partition.current.partition

  # Which call this is: the root's managed call, or security's standalone run. The
  # root never passes iam_owner, so it keeps the default and is the managed call.
  is_managed_call    = var.iam_owner == "braintrust"
  is_standalone_call = var.iam_owner == "customer"

  # ARN prefixes for the external lookups and the standalone scopes.
  role_arn_prefix             = "arn:${local.partition}:iam::${var.account_id}:role/"
  instance_profile_arn_prefix = "arn:${local.partition}:iam::${var.account_id}:instance-profile/"

  # The source modules disagree on whether a caller's BraintrustDeploymentName
  # tag can override the deployment name. Each role keeps its source module's
  # merge order, so moving it into this module doesn't change its tags.
  common_tags                      = merge({ BraintrustDeploymentName = var.deployment_name }, var.custom_tags)
  common_tags_deployment_name_wins = merge(var.custom_tags, { BraintrustDeploymentName = var.deployment_name })

  # Marks who owns the IAM this module creates: "braintrust" on the root's
  # managed call, "customer" when security runs the module on its own. Merged
  # last so callers can't override it. Each variant keeps the merge order of the
  # tags it extends.
  iam_tags                      = merge(local.common_tags, { BraintrustIAMOwner = var.iam_owner }, local.input_match_tags)
  iam_tags_deployment_name_wins = merge(local.common_tags_deployment_name_wins, { BraintrustIAMOwner = var.iam_owner }, local.input_match_tags)

  # These tie security's standalone call to infrastructure's external call. The
  # roles carry the region their policies were built for and a hash of the inputs
  # that shape them, and infrastructure's plan checks both (see the
  # external_role_checks output). Only the standalone call sets them. The managed
  # call looks nothing up, and tags on every managed role would add an in-place
  # update to each of them in the v8 apply. They come after the owner tag, so a
  # caller tag can't override them. Terraform sees this local as configuration on
  # every role even when it is empty, so every role depends on every hashed input,
  # and a caller resource that reads a role ARN output can't feed a hashed input.
  input_match_tags = local.is_standalone_call ? {
    BraintrustIAMDeploymentRegion = var.region
    BraintrustIAMConfigHash       = local.policy_inputs_hash
  } : {}

  # Default role names are defined once, here. override_iam_names changes only
  # the entries it lists, and role_names below is what a role takes its name
  # from and what role_names exposes to anything that has to look a role up.
  default_role_names = {
    db_monitoring                = "${var.deployment_name}-db-monitoring"
    brainstore_deployment_waiter = "${var.deployment_name}-brainstore-deployment"
    api_ecs_task_execution       = "${var.deployment_name}-api-ecs-task-exec"
    gateway_task_execution       = "${var.deployment_name}-gateway-task-exec"
    gateway_task                 = "${var.deployment_name}-gateway-task"
    api_handler                  = "${var.deployment_name}-APIHandlerRole"
    brainstore                   = "${var.deployment_name}-brainstore-ec2-role"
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

  role_names = {
    for key, default_name in local.default_role_names :
    key => try(var.override_iam_names["role.${key}"].name, default_name)
  }

  # Null leaves path unset, so the provider keeps its default, "/", and an
  # existing role shows no diff. Only an override sets it.
  role_paths = {
    for key in keys(local.default_role_names) :
    key => try(var.override_iam_names["role.${key}"].path, null)
  }

  # The same, for instance profiles.
  instance_profile_names = {
    brainstore = try(var.override_iam_names["instance_profile.brainstore"].name, "${var.deployment_name}-brainstore-instance-profile")
  }

  instance_profile_paths = {
    brainstore = try(var.override_iam_names["instance_profile.brainstore"].path, null)
  }

  # Built from the function names in modules/services, so the Scheduler invoke
  # policies don't wait for the functions, which wait for their execution roles.
  # This ends at the deployment name, and callers add "-<Function>". The services
  # module's lambda_function_arn_base ends at "function:" instead.
  #
  # This prefix, the managed policies, the Scheduler trust and the diagnostics
  # ARNs keep the data.aws_region and data.aws_caller_identity references they
  # had before this module took region and account_id, so a managed plan doesn't
  # change. The checks on those two data sources make them equal to var.region
  # and var.account_id. Everything added for a standalone run uses the variables.
  lambda_function_arn_prefix = "arn:${local.partition}:lambda:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:function:${var.deployment_name}"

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
  # The root's kms_key_arn defaults to "" and the root converts that to null
  # before calling this module. Security may copy the "" onto a standalone call,
  # so an empty string means no caller key here too.
  caller_kms_key_arn = var.kms_key_arn == "" ? null : var.kms_key_arn

  # The same for every other optional string that a policy or the inputs hash
  # reads. A policy can tell "" from null, as in a null check or a list built from
  # the value, and the hash can't, so the policies and the hash both read these
  # normalized values. Otherwise "" could drop a grant while the hash still matched.
  custom_ca_bundle_secret_arn                         = var.custom_ca_bundle_secret_arn == "" ? null : var.custom_ca_bundle_secret_arn
  custom_ca_bundle_kms_key_arn                        = var.custom_ca_bundle_kms_key_arn == "" ? null : var.custom_ca_bundle_kms_key_arn
  existing_brainstore_s3_bucket_arn                   = var.existing_brainstore_s3_bucket_arn == "" ? null : var.existing_brainstore_s3_bucket_arn
  existing_brainstore_s3_bucket_kms_key_arn           = var.existing_brainstore_s3_bucket_kms_key_arn == "" ? null : var.existing_brainstore_s3_bucket_kms_key_arn
  existing_code_bundle_s3_bucket_arn                  = var.existing_code_bundle_s3_bucket_arn == "" ? null : var.existing_code_bundle_s3_bucket_arn
  existing_code_bundle_s3_bucket_kms_key_arn          = var.existing_code_bundle_s3_bucket_kms_key_arn == "" ? null : var.existing_code_bundle_s3_bucket_kms_key_arn
  existing_quarantine_vpc_id                          = var.existing_quarantine_vpc_id == "" ? null : var.existing_quarantine_vpc_id
  existing_attachment_s3_bucket_arn                   = var.existing_attachment_s3_bucket_arn == "" ? null : var.existing_attachment_s3_bucket_arn
  existing_attachment_s3_bucket_kms_key_arn           = var.existing_attachment_s3_bucket_kms_key_arn == "" ? null : var.existing_attachment_s3_bucket_kms_key_arn
  postgres_connection_override_credentials_secret_arn = var.postgres_connection_override_credentials_secret_arn == "" ? null : var.postgres_connection_override_credentials_secret_arn
  database_credentials_kms_key_arn                    = var.database_credentials_kms_key_arn == "" ? null : var.database_credentials_kms_key_arn
  ai_gateway_usage_signing_key_arn                    = try(var.ai_gateway_usage_signing_key.arn, null) == "" ? null : try(var.ai_gateway_usage_signing_key.arn, null)
  function_secret_keys_secret_arn                     = try(var.function_secret_keys.secret_arn, null) == "" ? null : try(var.function_secret_keys.secret_arn, null)
  service_token_secret_keys_secret_arn                = try(var.service_token_secret_keys.secret_arn, null) == "" ? null : try(var.service_token_secret_keys.secret_arn, null)
  existing_brainstore_license_key_kms_key_arn         = try(var.existing_brainstore_license_key_secret.kms_key_arn, null) == "" ? null : try(var.existing_brainstore_license_key_secret.kms_key_arn, null)

  kms_key_arn                        = local.caller_kms_key_arn != null ? local.caller_kms_key_arn : var.created_resources.kms_key_arn
  brainstore_license_key_secret_arn  = var.existing_brainstore_license_key_secret != null ? var.existing_brainstore_license_key_secret.arn : var.created_resources.brainstore_license_key_secret_arn
  brainstore_license_key_kms_key_arn = local.existing_brainstore_license_key_kms_key_arn

  # An empty string means unset, as for the other hashed strings.
  existing_internal_observability_api_key_secret_arn = var.existing_internal_observability_api_key_secret_arn == "" ? null : var.existing_internal_observability_api_key_secret_arn
  internal_observability_api_key_secret_arn          = local.existing_internal_observability_api_key_secret_arn != null ? local.existing_internal_observability_api_key_secret_arn : var.created_resources.internal_observability_api_key_secret_arn
  brainstore_s3_bucket_arn                           = local.existing_brainstore_s3_bucket_arn != null ? local.existing_brainstore_s3_bucket_arn : var.created_resources.brainstore_s3_bucket_arn
  quarantine_vpc_id                                  = local.existing_quarantine_vpc_id != null ? local.existing_quarantine_vpc_id : var.created_resources.quarantine_vpc_id

  # Strip optional :json-key:version-stage:version-id so IAM Resource is the secret ARN.
  braintrust_api_extra_secret_arns = [
    for s in var.braintrust_api_extra_secrets : regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom)
  ]
  ai_gateway_extra_secret_arns = [
    for s in var.ai_gateway_extra_secrets : regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom)
  ]
  brainstore_extra_secret_arns = [
    for s in var.brainstore_extra_secrets : regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+", s.valueFrom)
  ]

  # OIDC issuer URL for the EKS cluster, for the IRSA trust on the shared API and Brainstore roles.
  eks_oidc_issuer_url = var.eks_cluster_arn != null && var.enable_eks_irsa ? data.aws_eks_cluster.cluster[0].identity[0].oidc[0].issuer : null
}

# The inputs that shape the policies, canonicalized so that equal intent gives an
# equal hash. Security's standalone call and the stack's external call both build
# this from their own variables, and the hash is a tag on the roles security
# creates. Every variable of this module belongs to one class (see the comment
# above the feature gates in variables.tf), and only the hashed class is here.
#
# Canonicalization:
#   - An optional string maps "" to null, because the root defaults some inputs to
#     "" where security may pass null.
#   - A boolean is compared with true, so null and false agree.
#   - A list is sorted and deduplicated, and a null list is empty. Order and
#     duplicates don't change the permissions.
#   - The two extra-secret lists stay separate, because they grant different roles.
#     Only the secret ARN counts, not the environment variable name or a :json-key:
#     suffix.
#   - Five inputs only shape a policy when another input turns them on, so each is
#     null or false while its gate is off. A leftover value on one side then doesn't
#     fail a plan whose policies match. The two ECS Exec flags are gated on the
#     transcript log group, because without it they add no policy (diagnostics.tf).
#     The existing observability secret is gated on internal_observability_enabled.
#     enable_brainstore_ec2_ssm isn't, because it also adds the SSM policy. Nothing
#     else is nulled, because a wrong entry would hide a real mismatch. postgres_connection_override_credentials_secret_arn
#     isn't gated: scopes.tf uses it without checking use_postgres_connection_override.
#   - A default value is dropped before hashing. With every input at its default
#     the hashed JSON is exactly {"deployment_name":"<name>"}, so a later release
#     that adds a hashed input with an off default doesn't change any existing
#     stack's hash. A default-off input and an absent one look the same.
#
# The key list and this canonicalization are part of the module's interface. A
# change to either changes every external stack's hash, and
# pins_config_hash_inputs_and_value fails when one does. A release that makes the
# change must say so in its notes. See "Upgrading an external stack" in
# docs/customer-managed-iam.md.
locals {
  policy_input_booleans = {
    use_deployment_mode_external_eks  = var.use_deployment_mode_external_eks
    internal_observability_enabled    = var.internal_observability_enabled
    enable_quarantine_vpc             = var.enable_quarantine_vpc
    enable_quarantine_pruner          = var.enable_quarantine_pruner
    enable_brainstore_ec2_ssm         = var.enable_brainstore_ec2_ssm
    brainstore_enable_export          = var.brainstore_enable_export
    api_ecs_enable_execute_command    = var.api_ecs_enable_execute_command
    ai_gateway_enable_execute_command = var.ai_gateway_enable_execute_command
    use_postgres_connection_override  = var.use_postgres_connection_override
  }

  policy_input_strings = {
    kms_key_arn                                         = local.caller_kms_key_arn
    custom_ca_bundle_secret_arn                         = local.custom_ca_bundle_secret_arn
    custom_ca_bundle_kms_key_arn                        = local.custom_ca_bundle_kms_key_arn
    existing_brainstore_s3_bucket_arn                   = local.existing_brainstore_s3_bucket_arn
    existing_brainstore_s3_bucket_kms_key_arn           = local.existing_brainstore_s3_bucket_kms_key_arn
    existing_code_bundle_s3_bucket_arn                  = local.existing_code_bundle_s3_bucket_arn
    existing_code_bundle_s3_bucket_kms_key_arn          = local.existing_code_bundle_s3_bucket_kms_key_arn
    existing_attachment_s3_bucket_arn                   = local.existing_attachment_s3_bucket_arn
    existing_attachment_s3_bucket_kms_key_arn           = local.existing_attachment_s3_bucket_kms_key_arn
    existing_quarantine_vpc_id                          = local.existing_quarantine_vpc_id
    postgres_connection_override_credentials_secret_arn = local.postgres_connection_override_credentials_secret_arn
    database_credentials_kms_key_arn                    = local.database_credentials_kms_key_arn
    diagnostics_transcript_log_group_name               = var.diagnostics_transcript_log_group_name
    ai_gateway_usage_signing_key_arn                    = local.ai_gateway_usage_signing_key_arn
    function_secret_keys_secret_arn                     = local.function_secret_keys_secret_arn
    service_token_secret_keys_secret_arn                = local.service_token_secret_keys_secret_arn
    existing_internal_observability_api_key_secret_arn  = local.existing_internal_observability_api_key_secret_arn
  }

  policy_input_lists = {
    external_attachment_s3_bucket_arns         = var.external_attachment_s3_bucket_arns
    external_attachment_s3_bucket_kms_key_arns = var.external_attachment_s3_bucket_kms_key_arns
    braintrust_api_extra_secret_arns           = local.braintrust_api_extra_secret_arns
    ai_gateway_extra_secret_arns               = local.ai_gateway_extra_secret_arns
    brainstore_extra_secret_arns               = local.create_brainstore_ec2 ? local.brainstore_extra_secret_arns : []
  }

  canonical_policy_booleans = { for name, value in local.policy_input_booleans : name => value == true }
  canonical_policy_strings  = { for name, value in local.policy_input_strings : name => value == "" ? null : value }
  canonical_policy_lists    = { for name, value in local.policy_input_lists : name => sort(distinct(coalesce(value, []))) }

  policy_input_values = merge(
    local.canonical_policy_booleans,
    local.canonical_policy_strings,
    local.canonical_policy_lists,
    {
      deployment_name = var.deployment_name

      # The license secret is the only nested input. Its KMS key is an optional string too.
      existing_brainstore_license_key_secret = var.existing_brainstore_license_key_secret == null ? null : {
        arn         = var.existing_brainstore_license_key_secret.arn
        kms_key_arn = local.existing_brainstore_license_key_kms_key_arn
      }

      # Each of these shapes a policy only when its gate is on. They replace the
      # entries of the same name above.
      existing_quarantine_vpc_id                         = local.canonical_policy_booleans.enable_quarantine_vpc ? local.canonical_policy_strings.existing_quarantine_vpc_id : null
      existing_internal_observability_api_key_secret_arn = local.canonical_policy_booleans.internal_observability_enabled ? local.canonical_policy_strings.existing_internal_observability_api_key_secret_arn : null
      api_ecs_enable_execute_command                     = local.canonical_policy_strings.diagnostics_transcript_log_group_name != null && local.canonical_policy_booleans.api_ecs_enable_execute_command
      ai_gateway_enable_execute_command                  = local.canonical_policy_strings.diagnostics_transcript_log_group_name != null && local.canonical_policy_booleans.ai_gateway_enable_execute_command
      diagnostics_transcript_log_group_name = (
        local.canonical_policy_booleans.api_ecs_enable_execute_command
        || local.canonical_policy_booleans.ai_gateway_enable_execute_command
        || local.canonical_policy_booleans.enable_brainstore_ec2_ssm
      ) ? local.canonical_policy_strings.diagnostics_transcript_log_group_name : null
    },
  )

  # Keeps only the inputs that aren't null, false or empty. The length test is
  # needed because sort(distinct()) returns a list(string), and comparing it with
  # [] is true for every list, empty or not.
  policy_inputs      = { for name, value in local.policy_input_values : name => value if value != null && value != false && !(can(length(value)) && try(length(value) == 0, false)) }
  policy_inputs_hash = sha256(jsonencode(local.policy_inputs))
}

data "aws_eks_cluster" "cluster" {
  count = var.eks_cluster_arn != null && var.enable_eks_irsa ? 1 : 0
  name  = split("/", var.eks_cluster_arn)[1]
}

data "aws_iam_policy_document" "ecs_task_assume_role" {
  statement {
    sid     = "AllowECSTasksAssumeRole"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}
