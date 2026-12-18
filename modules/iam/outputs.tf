output "role_names" {
  description = "Role names by key, from the naming definitions and override_iam_names. Always populated, including when create_iam is false and for the managed-only default and AIProxy invoke roles. They carry no readiness edge. Wire consumers to the ARN outputs below instead, because a live role can keep an older physical name."
  value       = local.role_names
}

output "instance_profile_names" {
  description = "Instance profile names by key, from the naming definitions. Always populated, including when create_iam is false. They carry no readiness edge. Wire consumers to the ARN outputs below instead."
  value       = local.instance_profile_names
}

# With create_iam = false each ARN comes from the role's lookup in lookups.tf,
# and the depends_on lists below name resources that don't exist. The managed-only
# default and AIProxy invoke roles have no lookup, so their outputs stay null.
#
# Each ARN output waits only for its own role's policies. A consumer that reads
# the ARN then waits for those policies, without a dependency on this whole
# module. One shared edge would form a cycle: the database reads the
# db_monitoring ARN, and the waiter policy waits on Brainstore fleets, which
# read the database port.

output "db_monitoring_role_arn" {
  description = "ARN of the RDS enhanced monitoring role."
  value       = var.create_iam ? one(aws_iam_role.db_monitoring[*].arn) : lookup(local.external_role_arns, "db_monitoring", null)

  depends_on = [aws_iam_role_policy_attachment.db_monitoring]
}

output "brainstore_deployment_waiter_role_arn" {
  description = "ARN of the Brainstore deployment waiter role."
  value       = var.create_iam ? one(aws_iam_role.brainstore_deployment_waiter[*].arn) : lookup(local.external_role_arns, "brainstore_deployment_waiter", null)

  # The waiter function can't start a rollout without this policy.
  depends_on = [aws_iam_role_policy.brainstore_deployment_waiter]
}

output "api_ecs_task_execution_role_arn" {
  description = "ARN of the API ECS task execution role."
  value       = var.create_iam ? one(aws_iam_role.api_ecs_task_execution[*].arn) : lookup(local.external_role_arns, "api_ecs_task_execution", null)

  # A task definition revision that references secrets needs GetSecretValue first.
  depends_on = [
    aws_iam_role_policy_attachment.api_ecs_task_execution_default,
    aws_iam_role_policy.api_ecs_task_execution_secrets,
  ]
}

output "gateway_task_execution_role_arn" {
  description = "ARN of the gateway task execution role."
  value       = var.create_iam ? one(aws_iam_role.gateway_task_execution[*].arn) : lookup(local.external_role_arns, "gateway_task_execution", null)

  # A task definition revision that references secrets needs GetSecretValue first.
  depends_on = [
    aws_iam_role_policy_attachment.gateway_task_execution_default,
    aws_iam_role_policy.gateway_task_execution_custom_ca_bundle_secret,
    aws_iam_role_policy.gateway_task_execution_secrets,
    aws_iam_role_policy.gateway_task_execution_redis_secret,
  ]
}

output "gateway_task_role_arn" {
  description = "ARN of the gateway task role."
  value       = var.create_iam ? one(aws_iam_role.gateway_task[*].arn) : lookup(local.external_role_arns, "gateway_task", null)

  # The task definition reads this ARN, so the service waits for these policies
  # before it starts tasks that call AssumeRole or Bedrock, or open Exec sessions.
  depends_on = [
    aws_iam_role_policy.gateway_task_customer_assume_role,
    aws_iam_role_policy.gateway_task_bedrock_inference,
    aws_iam_role_policy.gateway_task_usage_signing,
    aws_iam_role_policy.gateway_task_usage_event_wal_markers,
    aws_iam_role_policy.gateway_task_usage_event_kms_access,
    aws_iam_role_policy.gateway_task_diagnostics_transcripts,
    aws_iam_role_policy.gateway_task_diagnostics_execute_command,
  ]
}

output "gateway_usage_signing_key_id" {
  description = "KMS identifier for reading the default Gateway signing public key. Managed IAM returns the key ARN, and external IAM uses the deployment alias."
  value       = coalesce(one(aws_kms_key.gateway_usage[*].arn), local.gateway_usage_signing_key_alias)
}

# The shared API and quarantine roles have no readiness edge. Their consumers
# don't wait for these policies.

output "api_handler_role_arn" {
  description = "ARN of the shared API role. API ECS tasks use it as their task role, and the APIHandler and AIProxy Lambdas use it as their execution role."
  value       = var.create_iam ? one(aws_iam_role.api_handler[*].arn) : lookup(local.external_role_arns, "api_handler", null)
}

output "api_pool_management_policy_id" {
  description = "ID of the shared API role's pool management policy, for the Brainstore deployment gate to wait on. Null without dedicated compute."
  value       = one(aws_iam_role_policy.api_pool_management[*].id)
}

output "quarantine_function_role_arn" {
  description = "ARN of the execution role of quarantined Lambda functions. Null when quarantine is off."
  value       = var.create_iam ? one(aws_iam_role.quarantine_function[*].arn) : lookup(local.external_role_arns, "quarantine_function", null)
}

output "brainstore_role_arn" {
  description = "ARN of the Brainstore role. It supports EC2, ECS, EKS Pod Identity and IRSA."
  value       = var.create_iam ? one(aws_iam_role.brainstore[*].arn) : lookup(local.external_role_arns, "brainstore", null)

  # Brainstore on ECS reads this for its task role and host instance profile. The
  # upgrade self-test also wires it to the wrong workload.
  # Instance profiles need these permissions before Brainstore starts, and ECS hosts
  # need the container instance policy before they register.
  depends_on = [
    aws_iam_role_policy.brainstore_secrets_access,
    aws_iam_role_policy.brainstore_kms_policy,
    aws_iam_role_policy.brainstore_s3_access,
    aws_iam_role_policy.brainstore_ssm_parameter_access,
    aws_iam_role_policy.brainstore_cloudwatch_logs_access,
    aws_iam_role_policy.brainstore_cloudwatch_metrics,
    aws_iam_role_policy_attachment.brainstore_ecs_container_instance,
  ]
}

output "brainstore_instance_profile_arn" {
  description = "ARN of the Brainstore instance profile. Null when Brainstore doesn't run on EC2."
  value       = var.create_iam ? one(aws_iam_instance_profile.brainstore[*].arn) : one(data.aws_iam_instance_profile.external[*].arn)

  # The launch templates read this ARN, so the fleets wait for the permissions
  # that Brainstore needs at boot. None of these policies read fleet values.
  depends_on = [
    aws_iam_role_policy.brainstore_secrets_access,
    aws_iam_role_policy.brainstore_kms_policy,
    aws_iam_role_policy.brainstore_s3_access,
    aws_iam_role_policy.brainstore_ssm_parameter_access,
    aws_iam_role_policy.brainstore_cloudwatch_logs_access,
    aws_iam_role_policy.brainstore_cloudwatch_metrics,
    aws_iam_role_policy.brainstore_redis_secret_access,
  ]
}

output "automation_cron_role_arn" {
  description = "ARN of the AutomationCron execution role."
  value       = var.create_iam ? one(aws_iam_role.automation_cron[*].arn) : lookup(local.external_role_arns, "automation_cron", null)

  # The function's VPC config needs the managed VPC policy before it is created.
  depends_on = [
    aws_iam_role_policy_attachment.automation_cron_vpc_access,
    aws_iam_role_policy.automation_cron_topic_map_report_read,
  ]
}

output "billing_cron_role_arn" {
  description = "ARN of the BillingCron execution role."
  value       = var.create_iam ? one(aws_iam_role.billing_cron[*].arn) : lookup(local.external_role_arns, "billing_cron", null)

  depends_on = [aws_iam_role_policy_attachment.billing_cron_vpc_access, aws_iam_role_policy.billing_cron_pool_metrics]
}

output "catchup_etl_role_arn" {
  description = "ARN of the CatchupETL execution role."
  value       = var.create_iam ? one(aws_iam_role.catchup_etl[*].arn) : lookup(local.external_role_arns, "catchup_etl", null)

  depends_on = [aws_iam_role_policy_attachment.catchup_etl_vpc_access]
}

output "migrate_database_role_arn" {
  description = "ARN of the database migration function's execution role."
  value       = var.create_iam ? one(aws_iam_role.migrate_database[*].arn) : lookup(local.external_role_arns, "migrate_database", null)

  depends_on = [aws_iam_role_policy_attachment.migrate_database_vpc_access]
}

output "quarantine_pruner_role_arn" {
  description = "ARN of the quarantine pruner's execution role. Null when the pruner is off."
  value       = var.create_iam ? one(aws_iam_role.quarantine_pruner[*].arn) : lookup(local.external_role_arns, "quarantine_pruner", null)

  # VPC ENI permissions must be attached before the function config is updated.
  depends_on = [aws_iam_role_policy_attachment.quarantine_pruner_vpc_access]
}

output "quarantine_warmup_role_arn" {
  description = "ARN of the quarantine warmup function's execution role. Null when quarantine is off."
  value       = var.create_iam ? one(aws_iam_role.quarantine_warmup[*].arn) : lookup(local.external_role_arns, "quarantine_warmup", null)

  # The function can't create quarantine functions without its policy.
  depends_on = [
    aws_iam_role_policy_attachment.quarantine_warmup_vpc_access,
    aws_iam_role_policy.quarantine_warmup,
  ]
}

# Each schedule reads its invocation role through one of these outputs, so
# Scheduler can't validate a role before its invoke policy exists.

output "automation_cron_schedule_role_arn" {
  description = "ARN of the role that Scheduler assumes to invoke the AutomationCron function."
  value       = var.create_iam ? one(aws_iam_role.automation_cron_schedule[*].arn) : lookup(local.external_role_arns, "automation_cron_schedule", null)

  depends_on = [aws_iam_role_policy.automation_cron_schedule]
}

output "billing_cron_schedule_role_arn" {
  description = "ARN of the role that Scheduler assumes to invoke the BillingCron function."
  value       = var.create_iam ? one(aws_iam_role.billing_cron_schedule[*].arn) : lookup(local.external_role_arns, "billing_cron_schedule", null)

  depends_on = [aws_iam_role_policy.billing_cron_schedule]
}

output "catchup_etl_schedule_role_arn" {
  description = "ARN of the role that Scheduler assumes to invoke the CatchupETL function."
  value       = var.create_iam ? one(aws_iam_role.catchup_etl_schedule[*].arn) : lookup(local.external_role_arns, "catchup_etl_schedule", null)

  depends_on = [aws_iam_role_policy.catchup_etl_schedule]
}

output "quarantine_pruner_schedule_role_arn" {
  description = "ARN of the role that Scheduler assumes to invoke the quarantine pruner function. Null when the pruner is off."
  value       = var.create_iam ? one(aws_iam_role.quarantine_pruner_schedule[*].arn) : lookup(local.external_role_arns, "quarantine_pruner_schedule", null)

  depends_on = [aws_iam_role_policy.quarantine_pruner_schedule]
}

output "policy_inputs" {
  description = "The inputs that shape the policies, after canonicalization, and the object that BraintrustIAMConfigHash is the SHA-256 of. Security can compare it with the values in infrastructure's mismatch message."
  value       = local.policy_inputs
}

# Region and input-hash checks on the roles security created. They live on an
# output that nothing reads, not on the lookups, so a change upstream of a hashed
# input can't defer the lookups or make role ARNs unknown. A condition makes a
# data read depend on everything it references, and Terraform defers a data read
# that has conditions whenever an upstream resource has a pending change. See
# "Region and input-hash tags" in docs/customer-managed-iam.md.
# scripts/check-iam-dependencies fails when the lookups come to depend on a hashed
# input.
#
# Nothing should read this output. Reading it adds nothing: it is always null, and
# every role ARN output already waits for the upstream resources of every hashed
# input, because the hash tag is configuration on every role.
#
# A hashed input that is unknown at plan time, because its resource has a pending
# change, defers only these checks to apply. The lookups and their ownership
# postconditions still run at plan time.
output "external_role_checks" {
  description = "Always null. Carries the region and input-hash checks for the roles that security created."
  value       = null

  precondition {
    condition     = length(local.roles_with_wrong_region) == 0
    error_message = "Roles created by security's modules/iam call don't match this stack's region, ${var.region}: ${join("; ", local.roles_with_wrong_region)}. Their policies name resources in the wrong region, so the services fail with AccessDenied at runtime. Usually security's call has the wrong region, because IAM is global and its provider region doesn't have to match. Fix whichever call is wrong, and have security apply before you plan this stack again. A role with no BraintrustIAMDeploymentRegion tag needs security's modules/iam call applied again at this module version, which adds the tag in place. If your security team creates roles another way, tag each one BraintrustIAMDeploymentRegion = ${var.region}."
  }

  precondition {
    condition     = length(local.roles_with_wrong_inputs_hash) == 0
    error_message = "Roles created by security's modules/iam call don't match this stack's IAM inputs, which hash to ${local.policy_inputs_hash}: ${join("; ", local.roles_with_wrong_inputs_hash)}. Security's modules/iam call and this stack must pass the same values for the inputs in the must-match table in docs/customer-managed-iam.md. This stack's values are ${jsonencode(local.policy_inputs)}. Compare them with the policy_inputs output of security's call. If this stack changed an input on purpose, security applies the same change first. Otherwise restore this stack's input. A role with no BraintrustIAMConfigHash tag needs security's modules/iam call applied again at this module version, which adds the tag in place. If your security team creates roles another way, tag each one BraintrustIAMConfigHash = ${local.policy_inputs_hash}."
  }
}
