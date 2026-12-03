# Migrating to v8

Use this guide to upgrade a self-hosted v7 AWS data plane to **v8.0**. If Braintrust operates the deployment in your account, Braintrust checks the bootstrap before scheduling the upgrade and contacts you if it needs an update. Standard deployments run the API on ECS and use the private AI gateway in your VPC. Braintrust native inference still works through that gateway. If you use quarantine, external EKS or Loop, check the [deployment-specific instructions](#quarantine-external-eks-and-loop-deployments) before planning.

**Apply [v7.7.0](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane/releases/tag/v7.7.0) before upgrading to v8.** If quarantine is enabled, verify a quarantined function succeeds using the API role while the deployment is still on v7. [Quarantine upgrade steps](#switch-quarantine-calls-to-the-api-role)

**Before your first v8 plan**, back up your Terraform state securely and confirm that your state backend has versioning enabled. Once a v8 apply changes AWS resources, downgrading to v7 is unsupported. Restoring old state cannot undo those changes. If the apply stops partway, follow the [v8 recovery procedure](#rollback).

**New in v8: customer-managed IAM.** On a new deployment, you can manage roles, policies and instance profiles separately and have the data plane use them with `create_iam = false`. Keep the current ownership setting on existing deployments. Braintrust is considering a migration path to customer-managed IAM, but there is no concrete design or supported procedure yet. [Set up customer-managed IAM](#customer-managed-iam)

For an existing deployment, start with the [upgrade prerequisites and removed inputs](#upgrade-prerequisites-and-removed-inputs), then [compare your v8 plan with the expected changes](#reading-the-v8-plan). Use the [Scheduler cutover and recovery runbook](#scheduler-cutover-and-upgrade-recovery) to verify scheduled jobs after the apply. If you call child modules directly or use the KMS freeze guard, check the [child-module and KMS guidance](#direct-child-module-calls-and-kms-protection) before upgrading.

## 1. Finish the prerequisites on v7

1. [Plan and apply v7.7.0](#choose-your-v7-starting-release). If you are on an earlier major version, [upgrade one major version at a time](README.md#major-versions).
2. Update your Terraform runner (including CI) and your root `required_version` constraint to allow Terraform 1.17 or newer. If you use OpenTofu, use 1.13 or newer and review an upgrade plan against a copy of your state first. [Tooling details](#terraform-117-or-newer)
3. On a standard deployment, finish the ECS API and private gateway cutovers **while still on v7**. If you use the Lambda API, first move any settings you need from the `APIHandler` and `AIProxy` entries of `service_extra_env_vars` into the corresponding ECS API and gateway inputs. Leaving those keys behind silently drops the settings. Verify your API and model traffic on v7, then get a clean v7 plan. [Cutover settings](#before-you-upgrade)
4. If quarantine is enabled, [switch the API to its own credentials](#switch-quarantine-calls-to-the-api-role) on v7. Wait for old API tasks or pods to drain and run a known quarantined function before upgrading the module.

## 2. Prepare the first v8 plan

Pin the module to v8.0 and remove the [inputs v8 no longer accepts](#remove-these-inputs). Check the rows that apply to your stack **before you run plan**.

| If your stack uses… | What to do |
| --- | --- |
| Scheduled jobs (standard deployments) | Check the Terraform deployer's Scheduler, EventBridge, IAM role-management and scoped `iam:PassRole` permissions. Check that the invocation roles' boundary and account policies allow each role to invoke its Lambda. Capture a baseline of each function's errors. [Permission list and simulations](#before-you-apply) |
| Loop on v7 Lambda MicroVMs | In the **first v8 configuration**, set `create_sandbox_service = false`, `enable_sandbox_service = false`, and `create_loop_runtime_microvm = true`. Otherwise the defaults switch backends and remove the old infrastructure in one apply. Migrate the fleet separately after the upgrade. [Subnet, provider, quota and permission checks](#before-you-upgrade-a-stack-with-loop) · [Staged cutover](#migrate-from-lambda-microvms) |
| External EKS | With quarantine enabled, complete the [Helm chart upgrade and invocation check](#switch-quarantine-calls-to-the-api-role) on v7. Remove any references to the [retired `quarantine_invoke_role_arn` output](#the-quarantine-invoke-role-is-removed). Keep Helm in charge of the API and gateway. Choose an API role trust that matches how pods get credentials. Defer optional trust restrictions until after the upgrade. External EKS skips the Scheduler cutover. [Trust options](#external-eks-needs-an-api-role-trust) |
| Customer-supplied keys, policies, or tags | Check for module role ARN outputs fed back into module inputs, conflicting KMS statement IDs, and a custom `BraintrustDeploymentName` tag. Check the deployer can tag the API ALB listener where applicable. [Role ARN cycles](#dont-feed-a-role-arn-back-into-the-module) · [Policy and tag changes](#policy-sids-the-api-role-trust-and-tags) |
| Older Braintrust service versions | Decide whether to roll services in this apply. Pin components you intend to upgrade separately. On v8, keep the API at v2.26.0 or newer for quarantine calls. [Service versions](#braintrust-service-versions) |
| Direct child-module calls | Check changed and removed child inputs before upgrading the caller. [Child-module changes](#if-you-call-a-child-module-directly) |

Keep the optional [KMS freeze guard](#optional-kms-freeze-guard) disabled during this upgrade. Enable it in a separate apply after verifying that the key and alias have no planned changes.

## 3. Review the plan and apply

Initialize the updated configuration and generate a plan using your [usual upgrade workflow](https://docs.braintrust.dev/admin/self-hosting/upgrade/routine). Review the actions for your configuration.

| What you see | How to assess it |
| --- | --- |
| Existing IAM roles and policies move into `module.iam` | The physical roles keep their names and identities. Policy documents, trust and tags can update in place. Stop if a moved role would be destroyed and recreated. |
| Terraform deletes the obsolete `<deployment>-APIHandler-Lambdas` policy and removes legacy attachments | Expected after the v7 ECS cutover. The shared `APIHandlerRole` itself must survive because API ECS tasks still use it. |
| Terraform deletes `<deployment_name>-QuarantineInvokeRole` | Expected after the v7 quarantine invocation check passes. The API now uses its own role. [Quarantine role removal](#the-quarantine-invoke-role-is-removed) |
| Scheduler group, schedules and invocation roles are created | Expect three jobs, or four with the quarantine pruner. Each legacy rule is disabled after its replacement schedule exists. The legacy rules and targets remain in v8.0. |
| API or gateway task revisions, Lambda versions, or Brainstore launch templates change | Check whether you also upgraded service versions. Budget time and capacity for that rollout. IAM address moves alone do not require it. |

Stop on any unexplained destroy or replacement, particularly for your database, workload buckets, or Brainstore fleets. Compare the diff with the [detailed plan reference](#what-changes-on-apply). Apply the reviewed plan once the changes match your configuration.

## 4. Verify the running deployment

- Use the existing API endpoint to read a known dataset row and run a gateway inference request. If you use Loop or quarantine, run a sandbox command or a known scorer through the same path you used on v7.
- For scheduled jobs, verify each schedule is enabled and its old rule is disabled. Check that **each target Lambda ran after the apply**, and compare errors with its baseline. Allow two job intervals, including two hours for the hourly pruner. [Verification commands](#after-you-apply)
- After a successful apply, run a fresh plan with the same inputs and confirm it shows no changes. If the apply stopped partway, check [which scheduled jobs still use their old rules](#if-the-apply-fails-part-way) and follow the [v8 recovery procedure](#rollback).

---

## Upgrade prerequisites and removed inputs

### Choose your v7 starting release

Pin the module to [v7.7.0](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane/releases/tag/v7.7.0), review the plan, and apply it before changing the module version to v8. Let any workload rollouts finish before planning v8. If quarantine is enabled, complete the [credential-switch checks](#switch-quarantine-calls-to-the-api-role) while still on v7.

### Terraform 1.17 or newer

The root data-plane module and its examples require Terraform `>= 1.17.0`.

v7 allows Terraform `>= 1.10.0`, so you can move every pipeline that applies this module to Terraform 1.17 while you're still on v7. Do that first. Then the v8 apply is the only change in that pipeline.

Check both the Terraform executable your automation runs and the `required_version` constraint in your root configuration. A pin below 1.17 in either place blocks the upgrade.

#### OpenTofu

Use OpenTofu 1.13 or newer. CI runs `tofu validate`. The automated upgrade tests run with Terraform. Generate a v8 plan against a copy of your current state. Once the changes match this guide, plan against your deployment state and apply the reviewed plan.

### Before you upgrade

Finish the v7 ECS cutover first. Your current v7 stack must run `enable_ecs_api = true` (the v7 default) and the private gateway, which is also the v7 default, so omitting all four of these is fine:

```hcl
create_ai_gateway             = true
enable_ai_gateway             = true
use_private_ai_gateway_origin = true
use_global_ai_gateway_origin  = false
```

With your AWS data-plane module still pinned to v7, run `terraform plan` and confirm it reports no changes. Then update the data-plane module version to v8.0.

Do **not** upgrade a stack that still sets `enable_ecs_api = false`. Cut over on v7 using [MIGRATION_V7.md](MIGRATION_V7.md), confirm traffic is healthy, then upgrade.

Before that cutover, move any `APIHandler` and `AIProxy` entries in `service_extra_env_vars` to `braintrust_api_extra_env_vars` (API ECS) or `ai_gateway_extra_env_vars` (gateway). API ECS and the gateway don't read the Lambda keys, so settings left there stop applying when traffic moves to ECS.

A stack on the hosted gateway (`use_global_ai_gateway_origin = true`), with no gateway, or with a private gateway that is built but not enabled must switch to the private gateway on v7 first. Set the values above (or remove them to take the defaults), apply, and confirm model traffic is healthy. The switch creates the gateway ECS service and its internal ALB, which add AWS charges, and moves CloudFront `/v1/proxy`, `GATEWAY_URL` and Loop onto it. Terraform waits for the gateway ECS service to reach steady state before callers move.

Complete the gateway cutover and verify model traffic on v7. Then remove `use_global_ai_gateway_origin` when you change the data-plane module version to v8. Keeping that input causes an `Unsupported argument` error. Combining the gateway cutover and the module upgrade in one apply is unsupported.

#### Don't feed a role ARN back into the module

Every role carries a tag that is built from the hashed inputs (see [Region and input-hash tags](#region-and-input-hash-tags)). Terraform sees that tag as configuration on every role, whether or not it ends up set, so each role, and each role ARN output, now depends on every hashed input. A resource of yours that reads a role ARN output and feeds a hashed input back into the module is a cycle on v8, where it planned on v7. For example, a customer KMS key whose policy grants `module.braintrust.quarantine_function_role_arn` and is passed as `kms_key_arn`.

The symptom is `Error: Cycle`, and the cycle names a role output and a hashed input. The hashed inputs are `deployment_name`, the feature gates, `kms_key_arn`, the custom CA, license secret, Brainstore bucket and attachment bucket inputs and their keys, `existing_quarantine_vpc_id`, the Postgres override secret, `diagnostics_transcript_log_group_name`, the extra secrets, the `function_secret_keys` and `service_token_secret_keys` keyrings, and `ai_gateway_usage_signing_key`. The must-match table under [External IAM mode](#standalone-iam-configuration) lists them all.

The fix is to grant by condition and not read the output. Give the key policy statement the account root as its principal, and limit it to the role with a condition:

```hcl
Principal = { AWS = "arn:aws:iam::<account_id>:root" }
Condition = {
  ArnLike = { "aws:PrincipalArn" = "arn:aws:iam::<account_id>:role/<deployment_name>-QuarantineFunctionRole" }
}
```

Don't build the role's ARN by hand and put it in `Principal`. On a new stack the role doesn't exist yet, and KMS rejects a principal that doesn't exist. The condition has no such check. On an existing stack this edit plans as one in-place update to the key policy, and the role is untouched.

### Remove these inputs

v8 no longer accepts these inputs. Delete them from your module block or the plan fails with `Unsupported argument`:

| Removed input | Why |
| --- | --- |
| `enable_ecs_api` | The API always runs on ECS. |
| `create_ai_gateway` | The private gateway (ECS service, internal ALB, and CloudFront VPC origin) always exists. |
| `enable_ai_gateway` | API ECS (`GATEWAY_URL`), Loop, and CloudFront `/v1/proxy` always use the private gateway. |
| `use_private_ai_gateway_origin` | CloudFront `/v1/proxy` always uses the private gateway. |
| `use_global_ai_gateway_origin` | The hosted-gateway option is gone. |
| `global_ai_gateway_origin_domain` | Only applied to the hosted gateway. |
| `use_global_ai_proxy` | Only applied to the AIProxy Lambda origin. |
| `api_handler_provisioned_concurrency` | APIHandler Lambda is gone. |
| `api_handler_reserved_concurrent_executions` | APIHandler Lambda is gone. |
| `api_handler_memory_limit` | APIHandler Lambda is gone. |
| `ai_proxy_reserved_concurrent_executions` | AIProxy Lambda is gone. |
| `ai_proxy_memory_limit` | AIProxy Lambda is gone. |

`service_extra_env_vars` no longer has `APIHandler` or `AIProxy` keys. Remove them. Terraform drops leftover keys without an error, so a value you forget to move silently stops applying. On an ECS-mode v7 stack they already had no effect on API ECS or the gateway; any value you still need belongs in `braintrust_api_extra_env_vars` or `ai_gateway_extra_env_vars` (see [Before you upgrade](#before-you-upgrade)).

## Reading the v8 plan

### What changes on apply

After the v7 prerequisites are complete, the upgrade plan shows the kinds of change below. Treat anything outside these lists as a reason to stop, and stop on any destroy or replacement that isn't listed.

#### The Lambda API path and the hosted gateway are removed

On a stack set up as above, the plan shows:

- The `api_gateway` entry in the `monitoring_contract` output keeps its shape and `enabled = false`; `name` and `stage` become null.
- The `CloudflareProxy` and `GatewayOrigin` origins are removed from the CloudFront distribution. Nothing routed to either on an ECS-mode stack with the private gateway.
- The `<deployment>-APIHandler-Lambdas` IAM policy and the `AWSLambdaVPCAccessExecutionRole` attachment are removed from the `APIHandlerRole`. The role itself stays: API ECS tasks use it.

Removing the old ingress paths leaves the existing ECS services, load balancers, database and Redis cluster in place.

If your stack runs older Braintrust services than v8 pins (v2.27.0), the plan also moves them to that version. That updates the API ECS and gateway task definitions and the Brainstore launch templates, so the API and gateway services roll and the Brainstore instances are replaced, as in any version upgrade. Budget the time and temporary capacity for that rollout.

CloudFront `/v1/proxy` always routes to the private gateway, never to the API ECS load balancer.

#### Policy Sids, the API role trust and tags

These are in-place updates. None of them replaces a resource, republishes a Lambda function, reruns the migration or rolls Brainstore.

- **Every module policy statement gets a Sid,** and existing Sids are renamed to the effect-first pattern (for example `S3Access` becomes `AllowReadWriteBuckets`). The plan shows `policy` updates on the module's inline and managed policies (`PutRolePolicy`, or a new default version for a managed policy) and `assume_role_policy` updates on its roles (`UpdateAssumeRolePolicy`). A stack whose main VPC the module creates also gets a policy update on that VPC's S3 gateway endpoint, because its unrestricted statement gains the `AllowAllS3` Sid. With Loop, quarantine, remote support or Flow Logs on, their roles, bucket policy and VPC endpoint policies update the same way.
- **The KMS key policy is rewritten once** (`PutKeyPolicy` on `module.kms[0].aws_kms_key.braintrust`). Only the nine Sids change. The account root statement keeps `kms:*` under its new Sid, `AllowAccountIAMPermissions`, so nobody loses access. If a statement in `additional_kms_key_policies` already uses one of the new Sids, rename yours first.
- **The shared API role stops trusting `lambda.amazonaws.com`.** v8 has no APIHandler or AIProxy Lambda, so the plan removes that trust statement. API ECS tasks keep their ECS tasks trust.
- **The API ALB's HTTP listener gets the module's tags.** The deploying principal needs `elasticloadbalancing:AddTags` on listener ARNs.
- **`BraintrustDeploymentName` is reserved.** It's now merged after `custom_tags`, so a caller tag can't change it. If your `custom_tags` sets `BraintrustDeploymentName` to anything other than `deployment_name`, expect a tag update on nearly every resource. IAM conditions and the KMS tag scope rely on that tag.

#### The quarantine invoke role is removed

With quarantine enabled, expect v8 to delete `<deployment_name>-QuarantineInvokeRole`, its inline policy and its `aws_iam_role_policies_exclusive` resource under `module.services_common`. The v7.7.0 apply already removes the module's default `QUARANTINE_INVOKE_ROLE` setting. An old task can get `AccessDenied` if the inline policy is removed while the task still uses the role, even if the role itself still exists. Complete the [API credential switch on v7](#switch-quarantine-calls-to-the-api-role) before this apply.

v8 also removes the root `quarantine_invoke_role_arn` output. Remove any references to it before planning v8, including the output block if you copied it from the v7 `braintrust-data-plane-external-eks-quarantine` example. A remaining reference causes an `Unsupported attribute` error.

#### External EKS needs an API role trust

The API role no longer trusts Lambda on external EKS, so an external-EKS stack now fails at plan time unless it sets one of these: `enable_eks_pod_identity = true`, `enable_eks_irsa = true` with `existing_eks_cluster_arn`, or `override_api_iam_role_trust_policy`. Set the one that matches how your pods get credentials.

With Pod Identity, you can also set `existing_eks_cluster_arn` and `eks_namespace` to limit the trust to your cluster and namespace. Both values condition the Brainstore role's trust as well as the API role's, and only one namespace is supported, so API and Brainstore pods must run in that namespace. A wrong value doesn't fail the apply. Pods lose their credentials at the next refresh instead.

Don't add these in the upgrade apply. Upgrade to v8 with your current trust inputs first, confirm the stack is healthy, then set the cluster and namespace in a separate apply.

#### IAM moves into `modules/iam`

v8 moves the module's IAM into a child module, `modules/iam`, so you can use it independently to manage a new deployment's IAM resources. Apart from the Sid, trust and tag updates above, managed stacks keep the same roles, names, trust documents, permissions and physical resources. The root module's `moved_state.tf` has a `moved` block for each resource, so these moves update state and nothing in AWS. The plan shows them as moves with no change. They don't republish a Lambda function, register a task definition revision or rerun the database migration.

This release moves these roles and the policies and attachments that belong to them. It also moves the Brainstore instance profile.

| Resource | Name | Old address | New address |
| --- | --- | --- | --- |
| RDS enhanced monitoring role | `<deployment_name>-db-monitoring` | `module.database.aws_iam_role.db_monitoring` | `module.iam.aws_iam_role.db_monitoring[0]` |
| Brainstore deployment waiter role | `<deployment_name>-brainstore-deployment` | `module.brainstore_deployment[0].aws_iam_role.waiter` | `module.iam.aws_iam_role.brainstore_deployment_waiter[0]` |
| API ECS task execution role | `<deployment_name>-api-ecs-task-exec` | `module.api_ecs[0].aws_iam_role.task_execution` | `module.iam.aws_iam_role.api_ecs_task_execution[0]` |
| Gateway task execution role | `<deployment_name>-gateway-task-exec` | `module.gateway_ecs[0].aws_iam_role.task_execution` | `module.iam.aws_iam_role.gateway_task_execution[0]` |
| Gateway task role | `<deployment_name>-gateway-task` | `module.gateway_ecs[0].aws_iam_role.task` | `module.iam.aws_iam_role.gateway_task[0]` |
| Shared API role | `<deployment_name>-APIHandlerRole` | `module.services_common.aws_iam_role.api_handler_role` | `module.iam.aws_iam_role.api_handler[0]` |
| Brainstore role | `<deployment_name>-brainstore-ec2-role` | `module.services_common.aws_iam_role.brainstore_role` | `module.iam.aws_iam_role.brainstore[0]` |
| Brainstore instance profile | `<deployment_name>-brainstore-instance-profile` | `module.brainstore[0].aws_iam_instance_profile.brainstore` | `module.iam.aws_iam_instance_profile.brainstore[0]` |
| Quarantine function role | `<deployment_name>-QuarantineFunctionRole` | `module.services_common.aws_iam_role.quarantine_function_role[0]` | `module.iam.aws_iam_role.quarantine_function[0]` |
| AutomationCron role | `<deployment_name>-AutomationCronRole` | `module.services[0].aws_iam_role.automation_cron_role` | `module.iam.aws_iam_role.automation_cron[0]` |
| BillingCron role | `<deployment_name>-BillingCronRole` | `module.services[0].aws_iam_role.billing_cron` | `module.iam.aws_iam_role.billing_cron[0]` |
| CatchupETL role | `<deployment_name>-CatchupETLRole` | `module.services[0].aws_iam_role.catchup_etl` | `module.iam.aws_iam_role.catchup_etl[0]` |
| Database migration role | `<deployment_name>-MigrateDatabaseFunctionRole` | `module.services[0].aws_iam_role.migrate_database` | `module.iam.aws_iam_role.migrate_database[0]` |
| Default role | `<deployment_name>-DefaultRole` | `module.services[0].aws_iam_role.default_role` | `module.iam.aws_iam_role.default[0]` |
| Quarantine pruner role | `<deployment_name>-QuarantinePrunerRole` | `module.services[0].aws_iam_role.quarantine_pruner_role[0]` | `module.iam.aws_iam_role.quarantine_pruner[0]` |
| Quarantine warmup role | `<deployment_name>-QuarantineWarmupRole` | `module.services[0].aws_iam_role.quarantine_warmup[0]` | `module.iam.aws_iam_role.quarantine_warmup[0]` |

The shared API, Brainstore and database monitoring roles keep `ignore_changes = [name]`, so a stack with an older physical role name keeps it.

#### Scheduled jobs move to EventBridge Scheduler

**This is a breaking change.** v8 replaces the four scheduled EventBridge rules with EventBridge Scheduler schedules, on every stack except external EKS, which has no `module.services` and so no rules, schedules or schedule roles. There's no state move from a rule to a schedule, so the apply creates the schedules and then disables each rule in place. The module is moving away from writing a Lambda resource-based permission for each scheduled job. Scheduler invokes each function through an execution role instead, and that role is the whole authorization path. The rules, their targets and their Lambda permissions stay for v8.0, disabled, so a failed Scheduler create leaves that job running on its rule. The release after v8.0 deletes them.

Read the [Scheduler cutover runbook](#scheduler-cutover-runbook) before you apply. It has the preflight checks, the checks to run afterwards and what to watch.

Nothing about the jobs themselves changes. The same four Lambda functions run on the same rates:

| Job | Schedule name | Rate |
| --- | --- | --- |
| AutomationCron | `<deployment_name>-automation-cron-schedule` | `rate(10 minutes)` |
| BillingCron | `<deployment_name>-billing-cron-schedule` | `rate(5 minutes)` |
| CatchupETL | `<deployment_name>-catchup-etl-schedule` | `rate(10 minutes)` |
| QuarantinePruner | `<deployment_name>-quarantine-pruner-schedule` | `rate(1 hour)`, only when `enable_quarantine_pruner` is `true` |

The schedule names are the old rule names, and the schedules run in UTC with the flexible time window turned off. Each one retries a failed delivery for up to 24 hours and 185 attempts, which is what an EventBridge rule target does by default. Scheduler invokes the function asynchronously, as the rules did, and there's still no dead-letter queue.

The plan shows these changes from the Scheduler cutover:

- Creates:
  - the schedule group `module.services[0].aws_scheduler_schedule_group.scheduled_jobs`, named `<deployment_name>-scheduled-jobs`
  - the schedules, `module.services[0].aws_scheduler_schedule.automation_cron`, `billing_cron`, `catchup_etl` and, with the pruner on, `quarantine_pruner[0]`
  - the four invocation roles, `module.iam.aws_iam_role.automation_cron_schedule[0]`, `billing_cron_schedule[0]`, `catchup_etl_schedule[0]` and `quarantine_pruner_schedule[0]`, which is there only with the pruner on
  - each role's inline invoke policy, `module.iam.aws_iam_role_policy.<job>_schedule[0]`
- In-place updates:
  - the rules `module.services[0].aws_cloudwatch_event_rule.automation_cron_schedule`, `billing_cron_schedule`, `catchup_etl_schedule` and `quarantine_pruner_schedule[0]`, with `state` changing to `DISABLED`. Terraform updates each rule only after its schedule exists.
- No destroys. The rules' targets (`aws_cloudwatch_event_target.automation_cron_target`, `billing_cron_target`, `catchup_etl_target` and `quarantine_pruner_target[0]`) and the four `aws_lambda_permission` resources for `events.amazonaws.com` don't change.

**The rules stay for v8.0.** The four rules, their targets and their Lambda permissions keep their v7 addresses, and the rules are disabled. They stay disabled for v8.0, and the release after v8.0 deletes them. We keep them for one release because deleting them in the same apply that creates the schedules has no ordering. If a Scheduler create failed, every job whose rule was already gone would stop. With the rules kept, a failed create leaves that job on its enabled rule. Upgrade through v8.0, because a stack that skips it gets the original single-apply swap, with the rules deleted and no order between the delete and the create.

A new managed stack creates all three for each job, with the rule disabled: three of each by default, and four with `enable_quarantine_pruner`. They never run anything, and the release after v8.0 deletes them everywhere, so disabled `<deployment_name>-*-schedule` rules on a new stack are expected. That costs one Lambda permission statement and two unused EventBridge objects per job for one release, because nothing in Terraform tells a new stack from an upgraded one. External stacks create the disabled rules and targets, with no Lambda permission. The permission is a resource-policy write, which [external IAM mode](#external-iam-mode-create_iam--false) leaves to the IAM administrator, and a disabled rule with no permission can't invoke anything. An external stack is new, so no running job needs the rule. Every principal that applies the module, an external stack's included, still needs the EventBridge rule permissions in the [preflight](#before-you-apply).

The four invocation roles are the only roles that v8 adds. Their default names are `<deployment_name>-AutomationCronScheduleRole`, `<deployment_name>-BillingCronScheduleRole`, `<deployment_name>-CatchupETLScheduleRole` and `<deployment_name>-QuarantinePrunerScheduleRole`. Each trusts `scheduler.amazonaws.com`, but only when the request comes from your account and from the `<deployment_name>-scheduled-jobs` group. Each allows `lambda:InvokeFunction` on its one function and nothing else.

##### What the jobs see differently

**The event payload.** An EventBridge rule sent each function a scheduled event. A schedule has no event unless you give it one, so the module rebuilds the same envelope as the schedule's input. Two values come from somewhere new:

| Field | v7 (rule) | v8 (schedule) |
| --- | --- | --- |
| `id` | A UUID for the event | The Scheduler execution ID, which is per delivery attempt and not a UUID |
| `resources` | The rule ARN | The schedule ARN |

`version`, `detail-type` (`Scheduled Event`), `source` (`aws.events`), `time`, `account`, `region` and `detail` (`{}`) keep their v7 shape. The built-in jobs log the event and continue running on their existing cadence. If your log processing uses the event ID or the `resources` field, update it to accept the Scheduler values above.

**The timing.** The module creates the schedules near the start of the apply, and then disables each rule once its schedule exists. The rate restarts when a schedule is created, so for each job one of these can happen:

- The first schedule run happens right away. AWS documents that a rate-based schedule with no start date starts invoking its target immediately, and all four schedules are rate-based with no start date. So an extra run at the cutover is the normal case, not an edge case. Each job is safe to run twice.
- An extra run is also possible from the rule side. An event the rule already submitted can still be in Lambda's asynchronous queue when the schedule's first run lands, and the rule and the schedule can overlap for a moment.
- Because the first schedule run is immediate, the gap between runs is normally under one interval. It's about two intervals only if that first delivery fails and is retried.

**The authorization.** A rule needed a Lambda permission that allowed `events.amazonaws.com` to call the function. A schedule doesn't. Scheduler assumes the job's invocation role and calls the function as that role. Two things follow:

- The principal that applies Terraform needs Scheduler and `iam:PassRole` permissions it didn't need before. The runbook lists them.
- A permissions boundary on the invocation roles can block the call. `permissions_boundary_arn` applies to the new roles like every other role the module creates.

#### The ownership marker and the bucket policy moves

Every stack gets a new `terraform_data.iam_ownership_mode` resource. It has no AWS object, so creating it changes nothing in AWS. See [External IAM mode](#external-iam-mode-create_iam--false) for what it does.

Customer-managed IAM introduces a choice about who writes S3 bucket policies and Lambda invocation permissions. On an existing module-managed stack, Terraform shows address moves to `[0]` for the code bundle and Lambda responses bucket policies and the permissions on the retained EventBridge rules. The policies continue to deny insecure transport, and the rules retain permission to invoke their functions. No manual state move is required. Stop if the plan proposes deleting these protections on a stack where the module manages them.

| Resource | Old address | New address |
| --- | --- | --- |
| Code bundle bucket policy | `module.storage.aws_s3_bucket_policy.code_bundle_bucket` | `module.storage.aws_s3_bucket_policy.code_bundle_bucket[0]` |
| Lambda responses bucket policy | `module.storage.aws_s3_bucket_policy.lambda_responses_bucket` | `module.storage.aws_s3_bucket_policy.lambda_responses_bucket[0]` |
| AutomationCron EventBridge permission | `module.services[0].aws_lambda_permission.allow_automation_cron_eventbridge` | `module.services[0].aws_lambda_permission.allow_automation_cron_eventbridge[0]` |
| BillingCron EventBridge permission | `module.services[0].aws_lambda_permission.allow_billing_cron_eventbridge` | `module.services[0].aws_lambda_permission.allow_billing_cron_eventbridge[0]` |
| CatchupETL EventBridge permission | `module.services[0].aws_lambda_permission.allow_eventbridge` | `module.services[0].aws_lambda_permission.allow_eventbridge[0]` |

The quarantine pruner's permission already had an index, `allow_quarantine_pruner_eventbridge[0]`, and keeps it. A rollback to v7 doesn't recreate any of these. Terraform treats the single-instance address as the same resource as `[0]`, so a v7 plan has nothing to do for them. Rollback is still unsupported, because of the [IAM moves](#rollback).

#### Braintrust service versions

If v8 pins newer service versions than your current v7 release, upgrading the module can also roll the API and gateway tasks, publish Lambda versions, refresh Brainstore instances and run database migrations. To schedule those changes separately:

1. While still on v7, record the current release tag for each deployed component. Use its existing override if set, otherwise use the component version pinned by the exact v7 module release you applied.
2. In your data-plane module call, set the inputs below for the components you run. Replace each placeholder with that component’s current tag. Run a v7 plan and verify that each selected service version stays the same. If you set `brainstore_version_override` for the first time, expect a new Brainstore launch template version even when the image tag stays the same. The startup script now contains the explicit override. Review any planned instance refresh, apply the pin change on v7, and verify fleet health and a clean v7 plan before upgrading.

   ```hcl
   lambda_version_tag_override     = "<current Lambda artifact tag>"
   braintrust_api_version_override = "<current API tag>"
   ai_gateway_version_override     = "<current gateway tag>"
   loop_runtime_version_override   = "<current Loop tag>"
   brainstore_version_override     = "<current Brainstore tag>"
   ```

3. With quarantine enabled, keep the compatible API version you verified during the [v7 credential switch](#switch-quarantine-calls-to-the-api-role). Keep the other pins when you upgrade the data-plane module to v8. Review the plan for unexpected version changes, apply, and verify service health.
4. When ready to roll out the v8 service versions, remove the temporary pins in a separate change. Keep any overrides you intend to manage independently. Review the resulting rollout and migration actions before applying.

## Scheduler cutover and upgrade recovery

### Scheduler cutover runbook

This is the checklist for the [Scheduler change](#scheduled-jobs-move-to-eventbridge-scheduler). Do the first part before you apply, and the rest during and after.

#### Before you apply

1. On every stack, confirm the principal that applies Terraform has these permissions. Without them, the apply fails at the Scheduler calls. Each job whose schedule wasn't created keeps running on its EventBridge rule, which stays enabled until a fixed v8 apply creates the schedule.
   - `scheduler:CreateScheduleGroup`, `scheduler:GetScheduleGroup`, `scheduler:DeleteScheduleGroup`, `scheduler:TagResource`, `scheduler:UntagResource` and `scheduler:ListTagsForResource`. The schedule group carries your custom tags, so removing one later needs `UntagResource`.
   - `scheduler:CreateSchedule`, `scheduler:GetSchedule`, `scheduler:UpdateSchedule` and `scheduler:DeleteSchedule`
   - `iam:PassRole` on the four `<deployment_name>-*ScheduleRole` roles, with `iam:PassedToService` set to `scheduler.amazonaws.com`
   - The IAM actions that create those four roles: `iam:CreateRole`, `iam:GetRole`, `iam:TagRole`, `iam:PutRolePolicy`, `iam:GetRolePolicy`, `iam:ListRolePolicies` and `iam:ListAttachedRolePolicies` on `role/<deployment_name>-*ScheduleRole`. Grant `iam:DeleteRolePolicy`, `iam:ListInstanceProfilesForRole`, `iam:DeleteRole` and `iam:UntagRole` on the same roles too. Without them, a role that was created but failed its read is tainted, and the replace that the fix-forward apply plans fails, as does a later destroy. `UntagRole` is needed when you remove a custom tag. If your deployer's IAM grants list role names, add these four names. If you set `permissions_boundary_arn`, `iam:CreateRole` must also allow that boundary.
   - The EventBridge rule permissions you already have: `events:PutRule`, `events:DescribeRule`, `events:PutTargets`, `events:ListTargetsByRule`, `events:TagResource`, `events:UntagResource` and `events:ListTagsForResource` on `rule/<deployment_name>-*-schedule`. Keep them, because v8.0 updates the rules. The release after v8.0 also needs `events:RemoveTargets` and `events:DeleteRule` to delete them.
   - `kms:DescribeKey` on the managed key, if you turn on `enable_kms_key_freeze`. Use the key's ARN (or `key/*`) as the IAM resource, not the alias ARN. A deployer that can already read the key needs nothing new.
1. Confirm that nothing above the invocation roles blocks `lambda:InvokeFunction` on the cron functions. That means your `permissions_boundary_arn`, if you set one, and any service control policy or resource control policy on the account. Once its schedule exists, each rule is disabled, so a schedule that can't invoke stops that job. The schedules are created and every delivery fails. Scheduler retries each event for up to 24 hours under the retry policy, if the error is retryable, and then drops it. Correct any `AccessDenied` error before the next scheduled run. The [boundary simulation](#check-the-permissions-boundary) below covers the boundary.
1. Note each cron function's Lambda `Errors` over the last day, as a baseline for the checks after the apply. Some jobs already error on new or idle stacks. AutomationCron times out on fresh sandboxes, so a nonzero error count alone isn't a cutover failure.
1. Confirm the stack meets the [starting-release requirement](#choose-your-v7-starting-release) and a v7 `terraform plan` is clean.

You can check the Scheduler and `iam:PassRole` permissions listed above with a simulation, which is read-only. Replace the placeholders with your account ID and deployment name, and `<principal_arn>` with the ARN of the role Terraform runs as. That's the role ARN (`arn:aws:iam::<account_id>:role/<name>`), not the assumed-role session ARN that `aws sts get-caller-identity` prints, which the simulator rejects.

```bash
aws iam simulate-principal-policy \
  --policy-source-arn <principal_arn> \
  --action-names scheduler:CreateScheduleGroup scheduler:GetScheduleGroup scheduler:DeleteScheduleGroup \
    scheduler:TagResource scheduler:UntagResource scheduler:ListTagsForResource \
  --resource-arns arn:aws:scheduler:<region>:<account_id>:schedule-group/<deployment_name>-scheduled-jobs \
  --query "EvaluationResults[?EvalDecision!='allowed'].[EvalActionName,EvalResourceName,EvalDecision]"

aws iam simulate-principal-policy \
  --policy-source-arn <principal_arn> \
  --action-names scheduler:CreateSchedule scheduler:GetSchedule scheduler:UpdateSchedule scheduler:DeleteSchedule \
  --resource-arns \
    arn:aws:scheduler:<region>:<account_id>:schedule/<deployment_name>-scheduled-jobs/<deployment_name>-automation-cron-schedule \
    arn:aws:scheduler:<region>:<account_id>:schedule/<deployment_name>-scheduled-jobs/<deployment_name>-billing-cron-schedule \
    arn:aws:scheduler:<region>:<account_id>:schedule/<deployment_name>-scheduled-jobs/<deployment_name>-catchup-etl-schedule \
    arn:aws:scheduler:<region>:<account_id>:schedule/<deployment_name>-scheduled-jobs/<deployment_name>-quarantine-pruner-schedule \
  --query "EvaluationResults[?EvalDecision!='allowed'].[EvalActionName,EvalResourceName,EvalDecision]"

aws iam simulate-principal-policy \
  --policy-source-arn <principal_arn> \
  --action-names iam:PassRole \
  --resource-arns \
    arn:aws:iam::<account_id>:role/<deployment_name>-AutomationCronScheduleRole \
    arn:aws:iam::<account_id>:role/<deployment_name>-BillingCronScheduleRole \
    arn:aws:iam::<account_id>:role/<deployment_name>-CatchupETLScheduleRole \
    arn:aws:iam::<account_id>:role/<deployment_name>-QuarantinePrunerScheduleRole \
  --context-entries "ContextKeyName=iam:PassedToService,ContextKeyValues=scheduler.amazonaws.com,ContextKeyType=string" \
  --query "EvaluationResults[?EvalDecision!='allowed'].[EvalResourceName,EvalDecision]"
```

The group and schedule actions use separate commands because the simulator checks every action against every resource, and a policy that scopes them to their own ARNs would print false failures if they were mixed. Omitting `--resource-arns` simulates `*`, which an ARN-scoped grant doesn't match, so always pass the real ARNs. Each command prints nothing when everything is allowed. Leave out the pruner schedule and role if `enable_quarantine_pruner` is `false`. A simulation may not reflect every organization policy, such as a service control policy, so a clean result doesn't guarantee the apply will work.

##### Check the permissions boundary

For the boundary in step 3, simulate each invocation role's policy against it. These are read-only calls, and the checker needs `iam:SimulateCustomPolicy`, `iam:GetPolicy` and `iam:GetPolicyVersion`.

**Note** - The commands here and the `import` examples below call the module `module.braintrust`. Use your own module address in its place. The examples in this repository call the module `braintrust-data-plane`, so their address is `module.braintrust-data-plane`.

First, save a v8 plan. Run it at the v8 module version, and don't apply it:

```bash
terraform plan -out=v8.tfplan
```

Then extract the planned inline policy from that plan, and fetch the boundary's default version:

```bash
terraform show -json v8.tfplan | jq -r '.resource_changes[] | select(.address=="module.braintrust.module.iam.aws_iam_role_policy.billing_cron_schedule[0]") | .change.after.policy' > billing-cron-schedule-policy.json
version=$(aws iam get-policy --policy-arn arn:aws:iam::123456789012:policy/spiderman-boundary --query Policy.DefaultVersionId --output text)
aws iam get-policy-version --policy-arn arn:aws:iam::123456789012:policy/spiderman-boundary --version-id "$version" --query PolicyVersion.Document --output json > boundary-policy.json
```

Then simulate:

```bash
aws iam simulate-custom-policy \
  --policy-input-list file://billing-cron-schedule-policy.json \
  --permissions-boundary-policy-input-list file://boundary-policy.json \
  --action-names lambda:InvokeFunction \
  --resource-arns arn:aws:lambda:us-east-1:123456789012:function:spiderman-BillingCron
```

Every job must return `"EvalDecision": "allowed"`. Repeat for AutomationCron, CatchupETL and, with the pruner on, QuarantinePrunerFunction. The simulator doesn't evaluate service control policies or resource control policies, so check those with whoever owns the organization's policies. A boundary whose statements have principal or request conditions (for example `aws:PrincipalTag` or `aws:SourceAccount`) evaluates those conditions without context, and can report the wrong decision. Supply the values with `--context-entries`, or check again after the apply with `aws iam simulate-principal-policy` against the real invocation role.

#### After you apply

1. Run `aws scheduler list-schedules --group-name <deployment_name>-scheduled-jobs`. It lists the schedules.
1. Run `aws events list-rules --name-prefix <deployment_name>-`. It lists the four cron rules (three without the pruner) with `State: DISABLED`.
1. Compare each cron function's Lambda `Errors` with the baseline you noted before the apply. A rise is a cutover signal. A count that matches the baseline isn't.
1. Confirm that each cron function really ran **after the apply finished**. A schedule can exist and still deliver nothing, for example when a boundary blocks the invoke. Runs from before the cutover don't count: the old rules triggered them, and one can still arrive from Lambda's queue. Note the time the apply finished, wait two intervals for each job (two hours for the pruner), then check that the function's Lambda `Invocations` metric is above zero **starting from that time**, or that its log group, such as `/braintrust/spiderman/spiderman-BillingCron` for a deployment named `spiderman`, has entries after it. Over the same window, Scheduler `InvocationAttemptCount` for the group should be above zero and `TargetErrorCount` should be zero.

For example, this prints the invocations of the BillingCron function since the apply finished. Set `APPLY_DONE` to that time in UTC.

```bash
APPLY_DONE=2026-11-20T18:00:00Z
aws cloudwatch get-metric-statistics --namespace AWS/Lambda --metric-name Invocations \
  --dimensions Name=FunctionName,Value=<deployment_name>-BillingCron \
  --start-time "$APPLY_DONE" --end-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --period 300 --statistics Sum
```

#### What to watch

Scheduler publishes its metrics at account level and with a `ScheduleGroup` dimension, which is `<deployment_name>-scheduled-jobs`. There's no per-schedule dimension, so they can't tell the four jobs apart. When a Scheduler metric looks wrong, use the Lambda `Invocations` metric per function to find the failing job. CloudWatch delivers Scheduler's metrics on a best-effort basis, so a missing data point means little on its own. Lambda's own metrics show what actually ran.

| Signal | What to look for |
| --- | --- |
| Lambda `Invocations` per cron function | Resumes within two intervals after the apply finishes |
| Lambda `Invocations` per cron function against its cadence | About one per interval (two per 10 minutes for BillingCron, one per 10 minutes for AutomationCron and CatchupETL, one per hour for the pruner). Twice the cadence for more than an interval means the rule and the schedule are both firing. |
| `AWS/Events` `TriggeredRules` per cron rule (`RuleName` dimension) | Drops to zero after the apply, because the rules are disabled. A rule that keeps triggering is still enabled, so its schedule wasn't created. |
| Lambda `Errors`, `AsyncEventsDropped`, `AsyncEventAge` | No rise after the cutover. Compare `Errors` with the baseline from the preflight. |
| Scheduler `InvocationAttemptCount` | Above zero for the group, which shows Scheduler is delivering |
| Scheduler `TargetErrorCount`, `TargetErrorThrottledCount`, `InvocationThrottleCount`, `InvocationDroppedCount` | Zero |
| Downstream, such as the billing telemetry flush and Brainstore automation queue depth | Stay in their normal ranges |

A broken invocation role, or a boundary that blocks the call, has a recognizable signature. Lambda `Invocations` drops to zero while Scheduler `TargetErrorCount` rises. Scheduler retries each event for up to 24 hours under the retry policy, if the error is retryable, and then drops it. Correct any `AccessDenied` error before the next scheduled run. With no dead-letter queue, the dropped events show up only in `InvocationDroppedCount`. If you fix the cause after several hours, the queued retries can arrive close together, which adds load on Postgres. The jobs are still safe to run twice. Scheduler counts a delivery as a success once Lambda accepts the event, so a failure inside the function is a separate Lambda signal.

#### If the apply fails part way

If schedule creation fails, follow the [v8 recovery procedure](#rollback). After a failed Scheduler create, some rules can still be enabled while others are disabled. Each enabled rule belongs to a job whose schedule doesn't exist yet, so that job is still running. The fixed apply creates the remaining schedules and disables those rules. A failure in the Brainstore waiter partway through doesn't stop the schedules from being created, because they don't wait for it.

On a new stack, Scheduler can attempt a delivery before the database migration finishes and the target function exists. That delivery fails. Once the function exists and the invocation role has access, Scheduler invokes it at the next scheduled time.

##### Interrupted apply

If Terraform is interrupted during apply, for example when a CI job is canceled, objects AWS already created can be missing from state. That can happen after `CreateScheduleGroup`, `CreateSchedule` or `CreateRole`. A clean API failure doesn't cause this, because Terraform saves state for those. Every re-apply then fails with "already exists" (`ConflictException` or `EntityAlreadyExists`) on that object. Until you import it, the schedule (if it was created) and the still-enabled rule both run, which is safe. Import only the objects the error names, with temporary `import` blocks in your root configuration. You never need to import an inline role policy. `PutRolePolicy` overwrites an inline policy and never fails with "already exists", so a lost inline policy needs no import, and the re-apply recreates it in place. If the interrupted run left the state locked, confirm that no apply is still running, then run `terraform force-unlock <lock-id>`.

**Note** - These examples call the module `module.braintrust`. Use your own module address in its place. The examples in this repository call the module `braintrust-data-plane`, so their address is `module.braintrust-data-plane`.

For a deployment named `spiderman` and the billing job, the blocks look like this:

```hcl
import {
  to = module.braintrust.module.services[0].aws_scheduler_schedule_group.scheduled_jobs
  id = "spiderman-scheduled-jobs"
}

import {
  to = module.braintrust.module.services[0].aws_scheduler_schedule.billing_cron
  id = "spiderman-scheduled-jobs/spiderman-billing-cron-schedule"
}

import {
  to = module.braintrust.module.iam.aws_iam_role.billing_cron_schedule[0]
  id = "spiderman-BillingCronScheduleRole"
}
```

The other jobs follow the same pattern: `automation_cron`, `catchup_etl`, and `quarantine_pruner[0]` for the schedule. The role keys are `automation_cron_schedule`, `catchup_etl_schedule` and `quarantine_pruner_schedule`, with role names `<deployment_name>-AutomationCronScheduleRole` and so on. Schedule import IDs are `<group>/<schedule name>`. On an external stack the standalone IAM configuration owns the invocation roles, so import only the `module.services` objects. Review the plan, apply, then remove the `import` blocks.

##### A schedule that can't invoke

If a job's schedule exists but every delivery fails, its rule is already disabled and the job has stopped. The signature is Lambda `Invocations` at zero with Scheduler `TargetErrorCount` rising. Typical causes are a boundary, a service control policy, or a broken invocation role. Re-enable that job's rule while you fix the cause:

```bash
aws events enable-rule --name spiderman-billing-cron-schedule
```

The rule still has its target and Lambda permission in v8.0, so the job resumes. Both triggers may invoke the function, which is safe. Don't re-apply the module until the invocation is fixed, because the apply disables the rule again. If the fix is a module input, apply it. That apply disables the rule again, so recheck `Invocations` and `TargetErrorCount` right away, and re-enable the rule if deliveries still fail. This works only on managed stacks in v8.0. An external stack has no rule permission, because it writes no Lambda permission, so enabling its rule invokes nothing. Correct the invocation role in the standalone IAM configuration. The release after v8.0 deletes the rules everywhere. It's a manual AWS write, so it needs the same change approval as any other write on that account.

## Database address

v8 makes the database module optional. The address of a module-created database moves from `module.database` to `module.database[0]`. A `moved` block keeps that apply in place. Leave `create_database` unset, or set it to `true`, and the instance is not replaced.

## Existing database

`create_database = false` with `existing_postgres_connection` uses a database this module does not create. The module does not import that instance and does not change it. The caller opens the database port for the security groups listed under [Existing Postgres database](README.md#existing-postgres-database). The credentials secret must be in the deployment account and region, and the Terraform identity must be able to read it during plan.

The CloudWatch companion module's RDS alarms still expect a module-owned instance. Leave those alarms off in this mode.

### Rollback

**If the v8 apply fails partway, keep the data-plane module pinned to v8.** Correct the error, generate a fresh v8 plan against the current state, review it and apply it to finish the upgrade. For scheduled jobs, [check which rules are still enabled](#if-the-apply-fails-part-way). We tested this recovery on a live stack. A direct downgrade to v7.5.0 failed during planning with a dependency cycle after both a completed and a partial v8 apply.

v7 also has no reverse `moved` block for the database address. A plan that got past the cycle above would destroy `module.database[0]` and create `module.database`, which recreates the RDS instance.

The rest of this section is the risk if a v7 plan gets past that failure. v7 has no `moved` blocks for the `module.iam` addresses. Such a plan on v8 state destroys the moved IAM at the new addresses and creates it again at the old ones. It also destroys the schedules, the schedule group and the four invocation roles. The EventBridge rules, targets and Lambda permissions stay in v8.0, so that plan doesn't create them again. It doesn't re-enable them either. In AWS provider v6.74.0, `aws_cloudwatch_event_rule` suppresses a `state` diff when the old value is set and the configuration is empty, and v7 sets no `state` on the AutomationCron, BillingCron and CatchupETL rules. So after that plan their schedules are gone and those three rules are still `DISABLED`, and the jobs stop silently until you apply v8 again or run `aws events enable-rule --name <deployment_name>-<job>-schedule` for each one (`automation-cron`, `billing-cron` and `catchup-etl`). Only the pruner rule comes back, because v7 sets `state = "ENABLED"` on it.

The create runs while the role still exists, because the destroy of the new address hasn't finished. AWS rejects a second role with the same name, so the apply will likely fail partway with `EntityAlreadyExists` and need a second apply once the destroys complete. The recreated roles also have new unique IDs. Until the second apply succeeds, you can expect:

- RDS enhanced monitoring stops, because the monitoring role is missing or has no policy attachment.
- ECS tasks can't pull secrets, so new API and gateway tasks fail to start and replacements stall.
- The gateway task loses the credentials it uses to assume roles in your account, so Bedrock calls through the gateway fail.
- The Brainstore deployment waiter can't start a rollout.
- The shared API role, which API ECS tasks use, loses its S3, KMS and export permissions until its policies are attached again.
- Running Brainstore instances lose access to their secrets, buckets and keys. Their instance profile and role are deleted, and the recreated role has a new unique ID, so the credentials they hold stop working. Plan on replacing the instances, because new ones can't start while the role or profile is missing.
- The Lambda functions that run as a recreated role lose log and VPC access.

A recreated role also breaks policies that you own. A policy that names one of these roles as a principal stores the role's unique ID when you save it, so it stops matching once the role has a new ID. That covers trust policies on roles in your accounts, such as the export roles you list in `s3_export_assume_role_arns`, and bucket and KMS key policies, including the ones on a bucket or key you supply yourself. The second apply doesn't touch them. You have to save each of them again.

Restoring a v7 state backup doesn't get you back either. The v8 apply creates newer task definition and launch template versions. A restored v7 state doesn't know about them, so they stay in AWS outside state. It also leaves the schedules, the schedule group and the invocation roles in AWS but outside state. The AutomationCron, BillingCron and CatchupETL rules stay disabled, because v7 sets no `state` on them, so each of those jobs runs once, on its schedule. The pruner rule is enabled again, because v7 sets `state = "ENABLED"`, so the pruner runs twice, on its rule and on its schedule. The rules aren't recreated. Cleaning that up needs separately reviewed manual work. Don't treat a state restore as a rollback procedure.

You can still move Loop back to its Lambda sandboxes on v8, using the steps in [Migrate from Lambda MicroVMs](#migrate-from-lambda-microvms):

- **Before step 4**, set `enable_sandbox_service = false` to return Loop to its Lambda sandboxes. Running Firecracker sandboxes lose outbound access, and their chats start fresh Lambda sandboxes.
- **After step 4**, setting `create_loop_runtime_microvm = true` and `enable_sandbox_service = false` creates new Lambda sandbox infrastructure. Sandboxes start fresh.

## Quarantine, external EKS and Loop deployments

### Switch quarantine calls to the API role

Complete this step while the data-plane module is still on v7 with the old invoke role and its policy still in place. On API v2.26.0, a nonempty `QUARANTINE_INVOKE_ROLE` tells the API to assume that role. An empty or unset value makes the API use its own credentials. Check that the role used by your API tasks or pods can invoke functions tagged `BraintrustQuarantine = true`. The v7 module grants this through `<deployment_name>-APIHandlerQuarantinePolicy`. Account policies and permissions boundaries must also allow the call.

**API on ECS**

Before applying [v7.7.0](#choose-your-v7-starting-release), check the API image the plan selects, including any `braintrust_api_version_override`. It must support direct invocation (v2.26.0 or newer). Remove any custom environment setting that still supplies the old role ARN. Review the API, ingest and background task revisions: the new `api` containers must have `QUARANTINE_INVOKE_ROLE` empty or unset. Stop if the plan removes the legacy role or takes away its permission to invoke quarantined functions. Apply v7.7.0, then wait for all three services to finish rolling and all old tasks to drain. Confirm the running tasks use the reviewed task revisions.


**API on external EKS**

Apply [data-plane v7.7.0](#choose-your-v7-starting-release) and complete the API rollout through Helm before applying v8. Upgrade to [Helm chart 7.5.0](https://github.com/braintrustdata/helm/releases/tag/7.5.0) or newer. Chart 7.5.0 ships API v2.26.0. Check that your values do not pin an older API image. Remove any explicit `QUARANTINE_INVOKE_ROLE` setting from the API pod configuration and roll all API workloads. Confirm that the replacement pods have the variable unset or empty and that the old pods have terminated.

**Verify before upgrading the data-plane module to v8.** Run a known quarantined function through the deployed API and confirm it returns its expected result. If it fails, stay on v7 and check the API role’s effective permissions. Keep the old invoke role and its policy in place while you investigate.

After the invocation succeeds and the old tasks or pods are gone, proceed with v8. If you manage a legacy invoke role separately, keep its role and policy until every API workload using them has passed this check.

### Quarantine proxy URL

The AI Proxy Function URL fallback is gone. API ECS sets `QUARANTINE_PROXY_URL` from, in order:

1. `quarantine_proxy_url`, if set.
2. The quarantine PrivateLink endpoint, when `use_private_gateway_quarantine_proxy` creates it.
3. `https://<cloudfront-domain>/v1/proxy`, which CloudFront serves from the private gateway.

This is the same selection a v7 ECS-mode stack already uses.

### External EKS

External EKS deployments never used these inputs. Remove them from the module block if present. Helm still owns the API and gateway.

### Loop Runtime sandboxes

Starting with v8, Loop Runtime runs its sandboxes on Sandbox Service: a private EKS fleet of Firecracker workers in the main VPC. Three flags control the sandbox backend:

| Input | v8 default | Job |
| --- | --- | --- |
| `create_sandbox_service` | `true` | Deploy the Firecracker fleet (EKS cluster, workers and installers) |
| `enable_sandbox_service` | `true` | Run Loop's sandboxes on the fleet; requires `create_sandbox_service` |
| `create_loop_runtime_microvm` | `false` | Create the Lambda MicroVM sandbox infrastructure that v7 always created with Loop |

The flags have no effect while `enable_loop_runtime` is false. Deployments without Loop need no changes.

#### Before you upgrade a stack with Loop

- **Stacks running Loop on v7 must pin the v7 values before the upgrade.** Otherwise the first v8 apply switches Loop and removes the Lambda MicroVM infrastructure in one apply, while MicroVMs may still be running. See [Migrate from Lambda MicroVMs](#migrate-from-lambda-microvms).
- The module requires AWS provider 6.37.0 or later. Run `terraform init -upgrade`.
- Check the EC2 On-Demand vCPU quota (`L-1216C47A`) in the Region. The fleet starts with one `t3.medium` system node (2 vCPUs) and one worker (8 vCPUs for `c8id.2xlarge`). The node autoscaler adds workers up to 401 nodes, and replacing the worker or system node group briefly runs both copies.
- With an existing VPC (`create_vpc = false`), supply three dedicated private subnets in distinct Availability Zones: `sandbox_service_existing_private_subnet_1_id`, `_2_id` and `_3_id`. Their routes must reach the public internet: the installer downloads Helm from `get.helm.sh`, and Python wheels from `files.pythonhosted.org`.
- Before creating Sandbox Service, check these permissions on your Terraform deployment role.
  - Use `eks:CreateAccessEntry` on the `<deployment_name>-sandbox` cluster and `eks:AssociateAccessPolicy` to grant `AmazonEKSClusterAdminPolicy` to the `<deployment_name>-sandbox-release` role's access entry.
  - Create and manage the cluster's Pod Identity associations with `eks:CreatePodIdentityAssociation`, `eks:DescribePodIdentityAssociation`, `eks:UpdatePodIdentityAssociation` and `eks:DeletePodIdentityAssociation`. Scope `iam:PassRole` to the Sandbox Service pod roles and the `pods.eks.amazonaws.com` service.
  - Use `lambda:InvokeFunction` on the `$LATEST` versions of `<deployment_name>-sandbox-tls` and `<deployment_name>-sandbox-release`. Terraform invokes both installers during the apply.

  The deployment role also needs permission to manage the EKS cluster, node groups and add-ons, Secrets Manager secrets and the VPC endpoint, the private Route 53 zone, and the internal NLB. The managed BYOC policies show how to scope the EKS and installer Lambda permissions. [`deployment-eks-policy.json`](managed-byoc/policies/deployment-eks-policy.json) · [`deployment-workload-policy.json`](managed-byoc/policies/deployment-workload-policy.json)

#### Fresh start

Enable Loop with the defaults. One apply creates the fleet, and no Lambda sandbox infrastructure is created:

```hcl
enable_loop_runtime = true
```

#### Migrate from Lambda MicroVMs

1. **Pin the v7 behavior**, then upgrade to v8 and apply. Nothing changes.

   ```hcl
   create_sandbox_service      = false
   enable_sandbox_service      = false
   create_loop_runtime_microvm = true
   ```

2. **Deploy the fleet beside the MicroVMs.** Loop keeps using Lambda. Loop tasks are not restarted. Check the EKS cluster, the worker node and the installer runs before continuing.

   ```hcl
   create_sandbox_service      = true
   enable_sandbox_service      = false
   create_loop_runtime_microvm = true
   ```

3. **Switch Loop.** New chats use Firecracker. Existing chats start fresh sandboxes; Lambda files and running processes are not migrated. Running MicroVMs keep their outbound path through Loop until step 4 removes them. The MicroVM infrastructure and the Loop task role's MicroVM policy (`LoopRuntimeSandbox`) are still there, so old Loop tasks, an ECS rollback and setting `enable_sandbox_service = false` all reach Lambda without recreating anything.

   ```hcl
   create_sandbox_service      = true
   enable_sandbox_service      = true
   create_loop_runtime_microvm = true
   ```

4. **Remove the MicroVM infrastructure** after running MicroVMs have expired: wait at least `loop_runtime_microvm_maximum_duration_seconds` (8 hours by default) after step 3. Loop tasks restart once to detach the MicroVM egress path. Removing the three inputs gives the same result.

   ```hcl
   create_sandbox_service      = true
   enable_sandbox_service      = true
   create_loop_runtime_microvm = false
   ```

<a id="external-iam-mode-create_iam--false"></a>

## Customer-managed IAM

By default, the data-plane module manages its IAM roles, policies and instance profiles (`create_iam = true`). For a new deployment, you can manage these resources in a separate configuration. Apply `modules/iam` with `iam_owner = "customer"` first, then set `create_iam = false` in the data-plane configuration. The data plane looks up the roles and instance profile. In this mode it creates no IAM resources, S3 bucket policies or Lambda permissions. Braintrust is considering a managed-to-customer IAM migration path for existing deployments. There is no concrete design or supported conversion procedure today.

**This is for new stacks only.** Don't set `create_iam = false` in the same apply as the v8 upgrade, and don't set it on a stack that already ran this module with `create_iam = true`. Converting a stack isn't supported.

### What stops you from converting a stack

The module catches honest mistakes at plan time where the check is cheap. It documents deliberate bypasses and doesn't defend against them. Two checks work together.

1. **The ownership tag.** `modules/iam` tags every role, managed policy and instance profile it creates with `BraintrustIAMOwner`. A stack that created its own IAM uses `braintrust`, and customer-managed roles use `customer`. With `create_iam = false` the plan fails unless every role the module looks up, and the role in the Brainstore instance profile, carries `customer`. A `braintrust` tag fails with a message that a module-managed stack owns the role. A missing tag fails too, which catches a stack that skipped v7.3.0.
2. **The ownership marker.** `terraform_data.iam_ownership_mode` stores the `create_iam` value that the stack first applied with and checks it on every later plan. Changing `create_iam` in either direction fails at plan time with `Resource postcondition failed` and the message `create_iam can't change on a stack that has already applied this module`. It fails regardless of name overrides, `existing_iam` references or legacy role names. It doesn't run on destroy plans, so a plain `terraform destroy` works on every stack. The marker is created only after every role and instance profile that this stack creates or looks up exists, so a failed IAM apply leaves no marker. On a managed stack that wait is wider than the roles: the Brainstore waiter's policy reads the Brainstore Auto Scaling group names and the waiter's log group, and the other policies read the KMS key, buckets and secrets, so the marker also waits for the database, the Brainstore groups, the waiter log group and the KMS key. A first apply that fails earlier leaves no marker. That keeps a stack that forgot `create_iam = false` able to plan again with the right value (see [If you forgot `create_iam = false`](#if-you-forgot-create_iam--false)).

On a stack that has applied v8, any plan that changes `create_iam` fails. On a stack that hasn't, typically a v7 stack on its first v8 apply, the tag check is the only guard. These are out of reach, and each leads to the same result on a stack without the marker: a `create_iam = false` plan that destroys every managed role, policy and instance profile.

- A manual state edit, including removing the marker.
- `-replace` or `taint` on the marker, which resets the stored value.
- Removing the whole configuration.
- A `-target` run that excludes the marker, and a stale saved plan.
- Tagging a module-managed role `customer`, or removing or changing its `braintrust` tag, on a stack without the marker.
- On a stack without the marker, name overrides, `existing_iam` references or legacy role names that point the lookups at roles you tagged `customer`, while the module-managed roles are still in state.

The result is a production outage, because ECS tasks, Brainstore and the Lambda functions lose their credentials, and it lasts until the IAM is rebuilt. Don't retag module-managed roles, and don't try to convert a stack with any of the above.

### What the module checks

Each lookup is a postcondition, so a failure stops the plan.

| Check | Fails when |
| --- | --- |
| Ownership tag | The role is tagged `braintrust`, has no `BraintrustIAMOwner` tag, or has any other value. |
| Account and partition | The role's ARN isn't in this account and partition. |
| Path | The path doesn't match the `override_iam_names` path, or `/` by default. An `existing_iam` ARN must match the lookup's ARN. |
| Distinct names | Two roles resolve to the same name, ignoring case. The Scheduler roles must differ from each other and from the Lambda execution roles. |
| Instance profile | The profile has no role, or its role isn't the Brainstore role. |
| Region tag | A role tagged `customer` has no `BraintrustIAMDeploymentRegion` tag, or the tag isn't this stack's region. |
| Inputs hash | A role tagged `customer` has no `BraintrustIAMConfigHash` tag, or the tag isn't the hash of this stack's inputs. |

The first five checks are postconditions on the lookups. The region and hash checks are preconditions on one output of `modules/iam`, `external_role_checks`, which nothing reads. They aren't on the lookups on purpose: a condition makes a data read depend on everything it references, and Terraform defers a read whose dependencies have a pending change. An unrelated tag edit on a resource behind one of the hashed inputs would then defer every lookup, make every role ARN unknown, replace task definitions and launch templates, and republish Lambda functions. [Region and input-hash tags](#region-and-input-hash-tags) explains what the two checks compare.

### Names

Every role and the Brainstore instance profile has a default name from `deployment_name`. The [role keys](#role-keys) table below lists them. Both maps default to `{}`, and both are rejected when `create_iam` is `true`.

```hcl
create_iam = false

override_iam_names = {
  "role.api_handler" = { name = "example-api", path = "/security/" }
}

existing_iam = {
  "role.gateway_task" = { arn = "arn:aws:iam::123456789012:role/security/example-gateway" }
}
```

`override_iam_names` changes only the fields you list. Pass the same map to `modules/iam` in the standalone IAM configuration, so the names it creates are the names this module looks up. `existing_iam` takes an exact reference when a lookup by name isn't right. Each reference is read back and checked like a name. The keys are `role.<key>`, using the keys in [Role keys](#role-keys), and `instance_profile.brainstore`. `role.default` isn't a key, because a standalone run doesn't create that role.

The standalone IAM module preserves existing names for `api_handler`, `brainstore` and `db_monitoring`. If changing `deployment_name` or adding, changing or removing a name override would rename one of these roles, the plan fails and reports its current name. Use names known at plan time so you see this check before applying.

For an intentional rename, schedule a maintenance window. Explicitly replace the affected `aws_iam_role` in the standalone IAM configuration with `terraform apply -replace=<resource-address>`, then immediately apply the data-plane configuration with the matching name. Workloads can lose access between applies because they still reference the old ARN. Renaming other roles also replaces them.

### Role keys

| Key | Role | Needed when |
| --- | --- | --- |
| `api_handler` | `<deployment_name>-APIHandlerRole` | Always |
| `api_ecs_task_execution` | `<deployment_name>-api-ecs-task-exec` | Always, with ECS |
| `brainstore` | `<deployment_name>-brainstore-ec2-role` | Always. The instance profile `<deployment_name>-brainstore-instance-profile` is `instance_profile.brainstore`. |
| `quarantine_function` | `<deployment_name>-QuarantineFunctionRole` | Quarantine on |
| `gateway_task_execution`, `gateway_task` | `<deployment_name>-gateway-task-exec`, `<deployment_name>-gateway-task` | Always |
| `db_monitoring` | `<deployment_name>-db-monitoring` | Always |
| `brainstore_deployment_waiter` | `<deployment_name>-brainstore-deployment` | Always |
| `automation_cron`, `billing_cron`, `catchup_etl`, `migrate_database` | `<deployment_name>-AutomationCronRole`, `-BillingCronRole`, `-CatchupETLRole`, `-MigrateDatabaseFunctionRole` | Always |
| `quarantine_pruner` | `<deployment_name>-QuarantinePrunerRole` | `enable_quarantine_pruner` |
| `quarantine_warmup` | `<deployment_name>-QuarantineWarmupRole` | Quarantine on |
| `automation_cron_schedule`, `billing_cron_schedule`, `catchup_etl_schedule` | `<deployment_name>-AutomationCronScheduleRole`, `-BillingCronScheduleRole`, `-CatchupETLScheduleRole` | Always |
| `quarantine_pruner_schedule` | `<deployment_name>-QuarantinePrunerScheduleRole` | `enable_quarantine_pruner` |

### What external mode rejects

The plan fails, with a message that names the input, for each of these:

- External EKS, Loop and MicroVM, remote support and the bastion, and module-managed Flow Logs.
- A module-managed main VPC or quarantine VPC. Supply `existing_vpc_id`, the existing subnets and, with quarantine, `existing_quarantine_vpc_id` and its three subnets.
- Quarantine PrivateLink, in public mode through `use_private_gateway_quarantine_proxy` and in private mode through `create_quarantine_api_access`.
- Inputs that put IAM content on the infrastructure side: `override_api_iam_role_trust_policy`, `override_brainstore_iam_role_trust_policy`, `permissions_boundary_arn`, `service_additional_policy_arns` and `brainstore_additional_policy_arns`. Set these inputs in the standalone IAM configuration.
- Nonempty `s3_export_assume_role_arns` or `ai_gateway_bedrock_assume_role_arns`. They only set permission scopes, which this module doesn't write in external mode. Pass these inputs to the standalone IAM module.
- `enable_eks_pod_identity = true`, `enable_eks_irsa = true`, and a non-null `existing_eks_cluster_arn` or `eks_namespace`. They only shape the role trust that this module doesn't render in external mode, so they would be silently ignored.

### Region and input-hash tags

The standalone IAM configuration and this stack have to agree on the inputs that shape the policies, and nothing used to check that. These are three ways they drift apart without a failure at plan time: a feature gate that one side leaves out, a `brainstore_enable_export` that the module defaults to `true` and `modules/iam` defaults to `false`, and a `region` that differs between the two. IAM is global, so the lookups find the roles anyway, and the policies then name resources in the wrong region.

So the standalone call (`iam_owner = "customer"`) tags every role, managed policy and instance profile it creates with two more tags, and this stack compares them with its own values.

| Tag | Value |
| --- | --- |
| `BraintrustIAMDeploymentRegion` | The `region` that the call received. |
| `BraintrustIAMConfigHash` | The SHA-256 of the canonical JSON of the inputs that shape the policies, 64 lowercase hex characters. |

A caller tag can't override either one, and this module's own managed call sets neither. The hash covers the inputs in the table in [Standalone IAM configuration](#standalone-iam-configuration), apart from `region`, `account_id` and `override_iam_names`, which have their own checks. It reveals nothing about the inputs, and none of them is secret. The canonical JSON makes equal intent give an equal hash:

- An empty string counts as unset.
- A boolean that's unset counts as `false`.
- A list is sorted and deduplicated. A secret list counts only the secret ARNs, so a different environment variable name or a `:json-key:` suffix changes nothing.
- `braintrust_api_extra_secrets` and `ai_gateway_extra_secrets` stay two lists, because they grant different roles. A secret moved from one to the other changes the hash.
- A default value is dropped. With every input at its default the JSON is `{"deployment_name":"<name>"}`, so a later release that adds an input that is off by default changes no stack's hash.
- `existing_quarantine_vpc_id` counts only with `enable_quarantine_vpc` on. `diagnostics_transcript_log_group_name` counts only with `api_ecs_enable_execute_command`, `ai_gateway_enable_execute_command` or `enable_brainstore_ec2_ssm` on. The two ECS Exec flags count only while `diagnostics_transcript_log_group_name` is set, because without a log group they add no policy, so turning ECS Exec on or off doesn't fail the plan. A leftover value on one side, with its gate off, doesn't fail a plan whose policies match.

`modules/iam` has an output, `policy_inputs`, with the canonical object that the hash covers. When the plan fails on the hash, the message prints this stack's object, so you can compare it with the standalone module output.

The hashed inputs and this canonicalization are part of the module's interface from v8.0.0. A release that changes either fails every external stack's plan until you apply the IAM configuration at that version, and its release notes say so. See [Upgrading an external stack](#upgrading-an-external-stack).

What these checks don't cover:

- A hashed input that is unknown at plan time, because its resource has a pending change, defers only this check. It runs during the apply, after that change, and can fail with other changes already made. A lookup is still deferred when its own arguments are unknown, for example when `override_iam_names` or `existing_iam` values come from resources created in the same apply. Then every check on that lookup, the ownership checks included, runs at apply. Other inputs that external mode accepts can come from resources in the same apply, such as a WAF ACL or a certificate, without deferring the lookups. The inputs that external mode requires to be null or empty must be literals: an expression that references a resource defers the lookups even when it evaluates to null.
- `depends_on` on your call to this module. Whenever that dependency has pending changes, Terraform defers the role lookups to the apply, and with them the region, hash and ownership checks, so a mismatch is reported only after other changes have started. Don't put `depends_on` on the module call.
- The hash covers inputs, not policy content. A policy that someone edited by hand after the standalone apply passes. So do two module versions that render different policies from the same inputs, which is why both calls must use the same version.
- Copying the tags onto roles that were built from other inputs.
- Inputs outside the hash, which is by design, and the four inputs above while their gate is off.
- A `-target` run. A target on anything that reads a role ARN pulls in the lookups, so their ownership, path and account checks still run. It doesn't pull in the output that nothing reads, so the region and hash checks are skipped.

Roles from a pre-release v8 head, or from tooling other than `modules/iam`, have neither tag and fail with a message that says so. Applying the standalone call again at the release version adds both in place. If you create roles another way, the message prints the values to copy.

### Standalone IAM configuration

Create the roles by running `modules/iam` on its own, with the source and version below. This is an example. Use the same values that you set on this module.

```hcl
module "braintrust_iam" {
  source = "github.com/braintrustdata/terraform-braintrust-data-plane//modules/iam?ref=<same_version_tag>"

  iam_owner  = "customer"
  create_iam = true

  deployment_name = "braintrust"
  region          = "us-east-1"
  account_id      = "123456789012"

  # The same sparse overrides that you pass to this module.
  # override_iam_names = {
  #   "role.api_handler" = { name = "example-api", path = "/security/" }
  # }

  # Feature gates: the values this stack will use. Set every one, even where it matches
  # the default. This module defaults brainstore_enable_export and enable_quarantine_vpc
  # to true, and modules/iam defaults both to false, so a call that leaves either one out
  # builds roles that don't match a stack on its defaults.
  enable_quarantine_vpc             = true
  enable_quarantine_pruner          = false
  enable_brainstore_ec2_ssm         = false
  brainstore_enable_export          = true
  api_ecs_enable_execute_command    = false
  ai_gateway_enable_execute_command = false

  # Caller-supplied resources: exact ARNs and IDs that exist before you apply either configuration.
  existing_quarantine_vpc_id = "vpc-22222222222222222"
  # kms_key_arn                = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
  # custom_ca_bundle_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-ca-bundle-AbCdEf"

  # Set both when this stack sets postgres_connection_override.
  # use_postgres_connection_override                    = true
  # postgres_connection_override_credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-AbCdEf"

  # Set these to the same values as this stack's inputs of the same name.
  # braintrust_api_extra_secrets          = []
  # ai_gateway_extra_secrets              = []
  # ai_gateway_usage_signing_key          = null
  # function_secret_keys                  = null
  # service_token_secret_keys             = null
  # diagnostics_transcript_log_group_name = "/braintrust/braintrust/diagnostics"

  # Standalone only. This stack rejects both lists in external mode.
  # s3_export_assume_role_arns          = []
  # ai_gateway_bedrock_assume_role_arns = []
}
```

The standalone call sets `iam_owner = "customer"`, so it doesn't create the default role. It rejects `create_iam = false`. It has no `created_resources`, so its policies scope module-created resources by name prefix, KMS alias and tag. `kms_key_arn = ""` means no caller key, as on this module.

Both calls must match on these inputs. A mismatch gives roles that don't fit the stack, or a lookup that can't find them. The last column names the check that catches it.

| Input | Where it comes from here | Checked by |
| --- | --- | --- |
| `deployment_name` | The same deployment. | The role lookups, through the default names, and the inputs hash |
| `region` | The region of this stack's provider. | The region tag. A check on `modules/iam` also fails a run whose provider region differs. |
| `account_id` | The account of this stack's provider. | The role lookups, because IAM is account-scoped, and a check on `modules/iam` |
| `override_iam_names` | This module's `override_iam_names`. | The role lookups, for names and paths |
| `use_deployment_mode_external_eks` | Leave it `false` on both. External mode rejects external EKS. | The inputs hash |
| `enable_quarantine_vpc`, `enable_quarantine_pruner` | The same inputs on this module. | The inputs hash |
| `braintrust_api_extra_secrets`, `ai_gateway_extra_secrets`, `function_secret_keys`, `service_token_secret_keys`, `ai_gateway_usage_signing_key` | The same inputs on this module. The execution roles read these secrets, the Brainstore role reads the keyrings when Brainstore runs on EC2, and the gateway task role signs with this key. | The inputs hash |
| `enable_brainstore_ec2_ssm`, `brainstore_enable_export`, `api_ecs_enable_execute_command`, `ai_gateway_enable_execute_command`, `diagnostics_transcript_log_group_name` | The same inputs on this module. | The inputs hash |
| `kms_key_arn`, `existing_quarantine_vpc_id` | The same inputs on this module. | The inputs hash |
| `custom_ca_bundle_secret_arn` and `custom_ca_bundle_kms_key_arn`, `existing_brainstore_license_key_secret`, `existing_brainstore_s3_bucket_arn` and `existing_brainstore_s3_bucket_kms_key_arn` | The same inputs on this module. | The inputs hash |
| `existing_attachment_s3_bucket_arn` and its key, `external_attachment_s3_bucket_arns` and `external_attachment_s3_bucket_kms_key_arns` | The same inputs on this module. | The inputs hash |
| `use_postgres_connection_override`, `postgres_connection_override_credentials_secret_arn` | Whether this module's `postgres_connection_override` is set, and its `credentials_secret_arn`. | The inputs hash |
| Module version | Pin both `source` lines to the same tag. | Nothing |

Use the same module version on both sides. Pin both `source` lines to the same tag. A hash only compares inputs, so two versions that render different policies from the same inputs pass.

When a shared input changes, apply the IAM configuration first, so this stack's lookups find the updated roles. The inputs hash enforces that order: this stack's plan fails until the IAM apply has retagged the roles with the new hash. [Changing a shared input](#changing-a-shared-input-on-an-external-stack) covers what that means for a removal.

#### Permissions for the IAM deployment role

The principal that applies the standalone call tags what it creates, and the tag values change on every hashed-input change, so it needs these on every apply and not only the first:

- `iam:TagRole`, `iam:TagPolicy` and `iam:TagInstanceProfile`, for the keys `BraintrustIAMOwner`, `BraintrustIAMDeploymentRegion` and `BraintrustIAMConfigHash`.
- The matching `iam:ListRoleTags`, `iam:ListPolicyTags` and `iam:ListInstanceProfileTags`.
- `iam:UntagRole`, `iam:UntagPolicy` and `iam:UntagInstanceProfile`, but only when a key goes away. That happens when `iam_owner` leaves `customer`, on a downgrade, or when you remove a `custom_tags` key.

Service control policies, organization tag policies and permissions boundaries must allow both new keys, as they must allow `BraintrustIAMOwner`. A `TagRole` that fails leaves the old hash on a role while its policies are already updated. See [If the plan fails on the region or inputs hash](#if-the-plan-fails-on-the-region-or-inputs-hash).

### Before you apply

Before the first data-plane apply, verify the IAM resources and account permissions below. Apply the bucket policies once the buckets exist.

- The roles and the Brainstore instance profile from the standalone call. The principal that applies it needs the tag permissions in [Permissions for the IAM deployment role](#permissions-for-the-iam-deployment-role).
- AWS services own their service-linked roles. Check that the roles for ECS, Application Auto Scaling, RDS, ElastiCache, Elastic Load Balancing and Auto Scaling already exist. Public deployments also need the CloudFront VPC origins role (`AWSServiceRoleForCloudFrontVPCOrigin`). Leave existing roles in place. If a required role is missing, have an authorized account administrator initialize it for the service before deployment. The supplied `scripts/create-service-linked-roles.sh` helper covers only Auto Scaling.
- For the principal that applies this stack: `iam:GetRole` and `iam:GetInstanceProfile` on the roles and the profile, which the lookups need even though nothing is created, `iam:GetRole` on `AWSServiceRoleForAutoScaling`, which the KMS module reads for its key policy, and `iam:PassRole` scoped to each role with the right `iam:PassedToService`.
- For the principal that applies this stack, the EventBridge rule permissions in the [Scheduler preflight](#before-you-apply). The stack creates the disabled rules and their targets in v8.0, even though it writes no Lambda permission. The release after v8.0 deletes them.
- The TLS-only policies on the three module-created buckets, applied after this stack creates them.

### Who owns what

You own the roles, their policies and the instance profile, and also the TLS-only policies on the three module-created buckets. This module no longer writes them when `create_iam = false`, and it doesn't check that they exist. Applying, enforcing and repairing them is your responsibility. The data-plane module still manages its buckets, log groups, functions and compute. If the module created the KMS key, it continues to manage the key and its policy. Changes to `additional_kms_key_policies`, tags or the module version can update the key or its policy. Keep the deployment role’s KMS permissions. The [optional KMS freeze guard](#optional-kms-freeze-guard) defaults to `false` and has limits.

Customer-managed policies scope the module's buckets, secrets, KMS key and Brainstore fleets by name prefix, the KMS alias `alias/braintrust/<deployment_name>` and tags, so it can create them before this module creates the resources. A bucket pattern such as `<deployment_name>-brainstore-*` also matches the buckets of a deployment whose name starts with `<deployment_name>-brainstore`. The module can't see other deployments, so pick deployment names that aren't prefixes of each other in one account, or use separate accounts. The Brainstore deployment waiter's policy is broader in the standalone call too: it covers every `<deployment_name>-brainstore*` Auto Scaling group, including the writer groups, where the managed call names only the reader and fast-reader groups.

Restrict who can create resources in two namespaces in your account: `alias/braintrust/*` KMS aliases, because a role scoped to `alias/braintrust/<deployment_name>` reaches whatever key carries that alias, and the `<deployment_name>-*` bucket names, because a bucket pattern reaches any bucket in the account that matches it.

### The first minutes of a new stack

Alias-based KMS authorization can take a few minutes to apply after the alias exists. On a new external stack you can see `AccessDenied` on KMS or Secrets Manager from the first API deployment, the database migration, the quarantine warmup or Brainstore. Apply again. If the second plan shows no changes, a service that already failed won't retry by itself. Force a new ECS deployment for the API and gateway services, or start an instance refresh on the Brainstore Auto Scaling groups.

### If the plan fails on the region or inputs hash

A `create_iam = false` plan that fails on `BraintrustIAMDeploymentRegion` or `BraintrustIAMConfigHash` means the standalone IAM configuration and this stack disagree ([Region and input-hash tags](#region-and-input-hash-tags)). The message lists the roles that don't match and prints the expected value. For the hash it also prints this stack's input values.

1. Compare the printed values with the `policy_inputs` output of the standalone IAM configuration. For a region failure, compare the `region` that each side passes.
1. If the printed values match the `policy_inputs` output of the standalone IAM configuration and the hash still differs, check that the IAM apply updated the role tags. A failed `iam:TagRole`, from a missing permission, a service control policy or a tag policy, leaves the old hash on a role while its policies are already updated. Fix the permission and reapply the IAM configuration.
1. Decide which side is wrong. If this stack changed an input on purpose, apply the same change to the IAM configuration first. If not, restore this stack's input.
1. Plan again after the IAM apply has finished. A role that has neither tag, which comes from a pre-release v8 head or from other tooling, needs the standalone call applied again at this module version. That adds both tags in place.

### Changing a shared input on an external stack

Apply the IAM configuration first for every change to an input in the must-match table, whether it adds something or removes it, because this stack's plan fails until the hashes match.

- An addition has no gap. Add the grant to the IAM configuration first, then this stack starts using it. An example is a new CA bundle secret or an extra secret.
- A removal opens an outage window. Examples are removing the CA bundle, removing an extra secret, or turning off `enable_quarantine_pruner`. The IAM apply drops the grant while this stack's running tasks, launch templates and functions still use it. Until this stack's apply finishes, new tasks fail to start, and anything that reads the dropped resource gets `AccessDenied`.

For a removal, follow these steps:

1. Agree one change window for the IAM and data-plane changes, and pause deploys for its length.
1. Before applying the IAM configuration, plan this stack with the new input. The hash precondition errors out, so the plan shows no resource diff. It only validates the hash and the printed values, which you compare with the hash tag in the IAM plan. This stack's first reviewable plan comes after the IAM apply, so budget that review into the window, along with any Brainstore instance refresh. You can also run a preview-only plan with `-target` on the consuming modules. It skips `external_role_checks`, so it shows resource diffs. Never apply it.
1. Apply the IAM configuration, then immediately apply the data-plane configuration.
1. To roll back before this stack has applied, restore the previous IAM input, apply it, then plan the data plane again.
1. To roll back after this stack has applied, fully or partly, both sides revert. Restore the previous IAM input first, because restoring a grant is an addition. Then this stack restores its previous input and applies.

During the window, running ECS tasks and Brainstore instances keep the secrets and settings they already loaded. New task starts, scale-outs, instance replacements and Lambda cold starts can fail. There's no two-phase removal mode.

### Upgrading an external stack

Both sides use the same module version. Upgrade the standalone IAM configuration first and apply it, then upgrade this stack and apply it, back to back. If the release notes say the hashed inputs or the canonicalization changed, this stack's plans fail on the hash during the gap between those two applies. That's expected, and it ends when this stack applies at the new version. A plan on the old version fails the same way after the IAM configuration has been upgraded.

### If you forgot `create_iam = false`

With `create_iam = true` on a new external stack, what happens depends on the names:

- If you used the default names, the role creates fail with `EntityAlreadyExists`. A different path doesn't avoid that, because IAM role names are unique across the account whatever their path.
- If this stack's call sets `override_iam_names` or `existing_iam`, its validation fails the plan before any role create, because both need `create_iam = false`.
- If you used other names and this stack's call sets neither, the creates succeed. The stack builds a second set of `braintrust`-tagged IAM with the default names next to the first, and the marker stores `true`.

So check a new external stack's first plan for `aws_iam_role` creates before you apply it. The recovery below depends on which of these happened.

If the apply failed on `EntityAlreadyExists`, the marker isn't there, because it waits for IAM. Set `create_iam = false` and plan again. That plan destroys whatever the failed apply created that external mode doesn't own. Typically that's `spiderman-DefaultRole` with its policy and attachment, since the standalone IAM module doesn't create that role. It also includes the three TLS-only bucket policies (Brainstore, code bundle and Lambda responses), if the failed apply created them, because `manage_s3_bucket_policies` follows `create_iam`. Review that destroy list before you apply. Wait for this apply to finish before writing bucket policies on those buckets. `DeleteBucketPolicy` removes the whole policy, so it would delete your policy statements too.

If the apply fully succeeded, the stack has a duplicate set of IAM and the marker holds `true`. A new stack has no data yet, so run `terraform destroy` on it and create it again with `create_iam = false`. If it partly succeeded, destroy the roles it created while `create_iam` is still `true`, before you flip it.

### If the marker holds the wrong value

This should only happen on a stack that applied a pre-release head without the marker's wait for IAM, or after a state edit. Recover only when `terraform state list` shows no `module.iam.aws_iam_role` other than `default`, so the stack really owns no IAM:

1. Set `create_iam` to the intended value.
1. Run `terraform plan -replace=terraform_data.iam_ownership_mode -out=marker.tfplan`. The postcondition runs at apply against the new value, so the plan doesn't fail on it.
1. Confirm the plan replaces only the marker. When you switch to external mode, the `default` role and bucket policy destroys described in the previous entry are also expected.
1. Run `terraform apply marker.tfplan`.

`-replace` on the marker is otherwise one of the [bypasses](#what-stops-you-from-converting-a-stack), and it leads to the outage described there. Never use it on a stack whose state holds module-managed roles.

### Teardown

A plain `terraform destroy` works on every stack, because the marker's check doesn't run on destroy plans.

If `enable_kms_key_freeze` is on, a destroy that stops after it deleted the KMS alias fails on the next try, because the guard's lookup can't read `alias/braintrust/<deployment_name>`. Set `enable_kms_key_freeze = false` and destroy again, or turn the guard off in an apply before you destroy. A key that's already scheduled for deletion doesn't block a destroy. Its alias still exists, so the lookup reads it, and the lookup's `PendingDeletion` postcondition doesn't run on a destroy plan. See [Optional KMS freeze guard](#optional-kms-freeze-guard).

On an external stack, destroy this stack before deleting its roles. The lookups run on destroy plans too, and a lookup that can't find its role fails the destroy plan, so deleting the roles first blocks the destroy. The lookups' postconditions don't run on a destroy plan, so a tag mismatch alone doesn't block it. If the roles have already been deleted, reapply the standalone IAM configuration to create them again, and then you destroy.

### Downgrading

A downgrade to a release before the marker, after the apply, removes the marker's protection. The tag check still fails an external-mode plan before it can destroy module-owned IAM, because a missing tag fails the check. Module-managed stacks keep the unsupported [rollback](#rollback) rules.

## Direct child-module calls and KMS protection

### If you call a child module directly

The database, Brainstore deployment, API ECS, gateway ECS, services and Brainstore EC2 modules no longer create the resources in the table above, and `services-common` no longer creates any IAM. The root module passes each role in to the module that uses it, and you must do the same if you call one of these modules yourself. `services-common` uses no role, so it takes none.

New required inputs, each taking the matching output of `modules/iam`:

| Module | New required inputs |
| --- | --- |
| `database` | `monitoring_role_arn` |
| `brainstore-deployment` | `waiter_role_arn` |
| `api-ecs` | `task_execution_role_arn` |
| `gateway-ecs` | `task_execution_role_arn`, `task_role_arn` |
| `services` | `automation_cron_role_arn`, `billing_cron_role_arn`, `catchup_etl_role_arn`, `migrate_database_role_arn`, `automation_cron_schedule_role_arn`, `billing_cron_schedule_role_arn` and `catchup_etl_schedule_role_arn`. Also `quarantine_pruner_role_arn`, `quarantine_pruner_schedule_role_arn` and `quarantine_warmup_role_arn`, which default to `null`. Set each when its feature is on. The module refuses to plan without `quarantine_pruner_schedule_role_arn` when `enable_quarantine_pruner` is `true`. |
| `brainstore-ec2` | `instance_profile_arn`, replacing `brainstore_iam_role_name`. The module no longer creates the instance profile or the Redis secret policy. |

`modules/iam` itself has new required inputs, `region` and `account_id`, and new optional inputs, `iam_owner`, `override_iam_names`, `existing_iam`, `use_postgres_connection_override` and `postgres_connection_override_credentials_secret_arn`. The two required ones keep a standalone run's policy scopes from depending on whose credentials it uses, and a check fails if either differs from the provider's. The `storage` module has a new `manage_s3_bucket_policies` input, and the `services` module has a new `manage_lambda_permissions` input. Both default to `true`, and the root module sets both from `create_iam`.

`loop-runtime-ecs` replaces the required `sandbox_egress_gateway_target_group_arn` string with the required `sandbox_egress_gateway_target_group_arns` map, keyed by sandbox backend. To keep Lambda MicroVMs, pass your existing ARN as a one-entry map:

```hcl
sandbox_egress_gateway_target_group_arns = {
  "Loop Sandbox Egress Gateway" = module.loop_runtime_sandbox_aws_microvm.egress_gateway_target_group_arn
}
```

The module also has two new optional inputs: `sandbox_service`, which selects Sandbox Service, and `create_sandbox_task_role_policy`, which keeps the MicroVM task policy while the MicroVMs still exist. Leave both unset to keep the v7 behavior.

`ingress` now requires `gateway_alb_arn` and `gateway_alb_dns_name`, which defaulted to `null` on v7. CloudFront always serves `/v1/proxy` from the private gateway, so pass the `gateway_alb_arn` and `gateway_alb_dns_name` outputs of `modules/gateway-alb`. The root module takes the DNS name from `modules/gateway-ecs`'s `gateway_url` output without the `http://` prefix, so CloudFront waits for the gateway service to be ready. Do the same if you call `gateway-ecs` too.

Removed inputs, which now belong to `modules/iam` or are gone:

| Module | What they were | Removed inputs |
| --- | --- | --- |
| `database`, `brainstore-deployment`, `api-ecs`, `gateway-ecs` | Permissions boundary | `permissions_boundary_arn` |
| `api-ecs`, `gateway-ecs` | KMS keys for secrets that a policy reads | `custom_ca_bundle_kms_key_arn`, `brainstore_license_key_kms_key_arn` |
| `gateway-ecs` | Gateway policy settings | `bedrock_assume_role_arns`, `diagnostics_transcript_log_group_name` |
| `gateway-ecs` | Bucket ARNs that gateway policies name | `brainstore_s3_bucket_arn`, `brainstore_s3_bucket_kms_key_arn` |
| `ingress` | Lambda API and hosted-gateway origins, which v8 removes | `api_handler_function_arn`, `ai_proxy_function_url`, `enable_ecs_api`, `use_global_ai_proxy`, `use_private_ai_gateway_origin`, `use_global_ai_gateway_origin`, `global_ai_gateway_origin_domain` |
| `services` | Permissions boundary | `permissions_boundary_arn` |
| `services-common` | Permissions boundary | `permissions_boundary_arn` |
| `services-common` | Role trust settings | `eks_cluster_arn`, `eks_namespace`, `enable_eks_pod_identity`, `enable_eks_irsa`, `enable_ecs`, `override_api_iam_role_trust_policy`, `override_brainstore_iam_role_trust_policy` |
| `services-common` | Settings that add or change role policies | `api_ecs_enable_execute_command`, `enable_brainstore_ec2_ssm`, `diagnostics_transcript_log_group_name`, `service_additional_policy_arns`, `brainstore_additional_policy_arns`, `brainstore_enable_export`, `s3_export_assume_role_arns` |
| `services-common` | Bucket and database ARNs that policies name | `database_secret_arn`, `brainstore_s3_bucket_arn`, `brainstore_s3_bucket_kms_key_arn`, `code_bundle_s3_bucket_arn`, `lambda_responses_s3_bucket_arn`, `attachment_s3_bucket_arn`, `attachment_s3_bucket_kms_key_arn`, `external_attachment_s3_bucket_arns`, `external_attachment_s3_bucket_kms_key_arns` |
| `services-common` | Secret ARNs that policies name | `brainstore_license_key_secret_arn`, `brainstore_license_key_kms_key_arn`, `brainstore_custom_ca_bundle_secret_arn`, `brainstore_custom_ca_bundle_kms_key_arn` |
| `services-common` | Keyring secret ARNs that the Brainstore policy names | `function_secret_arn`, `service_token_secret_arn`. Pass them to `modules/iam` as `function_secret_keys = { secret_arn = ... }` and `service_token_secret_keys = { secret_arn = ... }`. |

Each `modules/iam` output waits only for the policies of its own role, so the consumer still waits for the permissions it needs.

`modules/iam` also exposes `role_names` and `instance_profile_names`, maps from each role or profile key to its default name. They're always filled in, and they carry no wait for any policy, so read the ARN outputs when a resource has to wait for a role.

It also exposes `policy_inputs`, the canonical object that `BraintrustIAMConfigHash` is the hash of, and `external_role_checks`, which is always `null` and exists to carry the region and input-hash checks. Don't read `external_role_checks`. Reading it adds nothing: it is always `null`, and every role ARN output already waits for the upstream resources of every hashed input (see [Before you upgrade](#dont-feed-a-role-arn-back-into-the-module)).

Removed outputs. `services-common` no longer creates these roles, so its outputs for them are gone. Read the matching `modules/iam` output instead:

| Module | Removed output | Replacement in `modules/iam` |
| --- | --- | --- |
| `services-common` | `api_handler_role_arn` | `api_handler_role_arn` |
| `services-common` | `api_handler_role_name` | `role_names["api_handler"]`. This is the default name. A live role can keep an older physical name, so take the name from the ARN output if you need the live one. |
| `services-common` | `brainstore_iam_role_arn` | `brainstore_role_arn` |
| `services-common` | `brainstore_iam_role_name` | `brainstore_instance_profile_arn`, which now carries the wait for the Brainstore policies. `role_names["brainstore"]` gives the default role name. A live role can keep an older physical name, so take the name from `brainstore_role_arn` if you need the live one. |
| `services-common` | `quarantine_invoke_role_arn` | None. The role is removed (see [The quarantine invoke role is removed](#the-quarantine-invoke-role-is-removed)). |
| `services-common` | `quarantine_function_role_arn` | `quarantine_function_role_arn` |

**Note** - The `moved` blocks live in the root module's `moved_state.tf`, and Terraform applies them only to the root module's own addresses. If you call a child module directly, your state has the old addresses and the root blocks don't reach them. Add your own `moved` blocks that map each old address to wherever you create the resource now, or the next apply destroys and recreates it. The root module's `moved_state.tf` is the complete list of addresses to move. The table above has one row per role, but each role also has policies and attachments that need their own blocks.

### Optional KMS freeze guard

`enable_kms_key_freeze` defaults to `false`. When you turn it on, the module adds a guard that fails any plan whose configuration would change the module-created KMS key or its alias. It also adds a plan-time lookup that fails the plan when the key is scheduled for deletion.

Turn it on in a later apply after the v8 upgrade, not in the upgrade apply itself. A guard created in an apply can't block changes planned in that same apply: its stored values aren't known until it exists, so the check passes and the change goes through. That's why you turn it on in a later apply, and why you should read the key and alias entries in the plan that turns it on. Turn it on only against a plan that shows no key or alias changes.

On a new stack, turn it on in an apply after the first one, not in the apply that creates the key. This is a permanent rule, not a temporary one. The deletion lookup reads the key through its alias, `alias/braintrust/<deployment_name>`, and on a new stack the alias doesn't exist until the first apply creates it, so a plan that turns the guard on in that apply fails.

Once it's on, any plan whose configuration changes the key policy, description, enabled state, whether rotation is on, tags (including provider `default_tags`), alias, or an argument that forces key replacement fails at plan time. The error names the attribute that changed. For a value that isn't long, it shows the stored and the planned values too.

The deletion lookup calls `kms:DescribeKey` through the alias. Use the key's ARN (or `key/*`) as the IAM resource, not the alias ARN. A deployer that can already read the key needs nothing new.

If a plan fails reading `alias/braintrust/<deployment_name>` with the guard on, one of three things is true:

- The key doesn't exist yet. Turn the guard on in a later apply.
- The alias was deleted. Check the key before you turn the guard off, because with the guard off the plan creates a new key if the old one is scheduled for deletion. Do these first:
  1. Get the key ARN from `terraform state show 'module.kms[0].aws_kms_key.braintrust'`.
  1. Run `aws kms describe-key --key-id <key ARN>`.
  1. If the key is `PendingDeletion`, run `aws kms cancel-key-deletion --key-id <key ARN>` and `aws kms enable-key --key-id <key ARN>`.
  1. Turn `enable_kms_key_freeze` off and read the plan. It must show only the alias create and the removal of the guard and the lookup. If it creates or replaces `aws_kms_key.braintrust`, stop.

  Apply that plan, which recreates the alias, then turn the guard back on against a plan with no key or alias changes.
- The key's deletion finished. AWS deletes a key's aliases with it, so the read fails the same way. That key can't be recovered. A new key is the only option, and it's a decision to make knowingly, because everything encrypted with the old key is lost.

To make an agreed change, set `enable_kms_key_freeze = false`, apply, make the change and apply it, then set the flag back to `true` against a plan with no key or alias changes. You don't need any state commands. `terraform destroy` still works with the guard on.

A module release that changes the key policy fails a frozen stack's plan until you run the off/on cycle. A release that adds a protected attribute doesn't fail the plan. The new attribute isn't protected on a stack that was frozen before that release, and it takes effect after you run the off/on cycle. The release notes say when that applies.

The guard has limits. These are documented, not blocked:

- Out-of-band drift in the attributes the module configures is planned back to the configuration, and the guard doesn't block that. If rotation is disabled outside Terraform, the next plan turns it back on and the guard doesn't block that. If your deployer's IAM policy denies `kms:PutKeyPolicy`, `kms:DisableKey`, `kms:ScheduleKeyDeletion`, `kms:UpdateAlias`, `kms:DeleteAlias`, `kms:EnableKeyRotation`, `kms:DisableKeyRotation`, `kms:TagResource` and `kms:UntagResource` on the key and alias, that apply fails with `AccessDenied`.
- A rotation period changed outside Terraform isn't detected or restored, because the module doesn't set it.
- A key scheduled for deletion outside Terraform isn't planned back. A key in `PendingDeletion` is already unusable, so the data plane is likely degraded now, and the deletion window is 7 days. The plan would create a new key and move the alias to it, so with the guard on, a plan-time check fails first. It tells you to run `aws kms cancel-key-deletion --key-id <key ARN>` and `aws kms enable-key --key-id <key ARN>`, then plan again. Don't apply a plan that creates a new key. A key whose deletion has finished can't be recovered. AWS deletes its aliases with it, so the plan fails reading the alias.
- If you change the alias outside Terraform and also delete the old key, the lookup finds the new key, which is enabled, so it doesn't fail. The old key drops out of state and the plan replaces it, with only the unknown `key_id` checks left to run at apply.
- Running `-replace` or `taint` on the key replaces it before the guard fails. Read a `-replace` plan for dependent replacements first, because resources that take the key ARN can be replaced in the same apply. What happens next depends on whether your deployer has the deny above:
  - **With the deny:** `ScheduleKeyDeletion` fails before a new key exists. The old key stays Enabled and in state, and there's nothing to cancel.
  - **Without the deny:** the old key goes to PendingDeletion, a new key is created and the alias moves to it, and then the guard fails. Recover within the 7-day deletion window:

    1. Run `CancelKeyDeletion` and `EnableKey` on the old key.
    1. Remove the new key from state, and import the old key's ID at `module.kms[0].aws_kms_key.braintrust`.
    1. Point the alias back at the old key.
    1. Find the resources that took the new key's ARN, and plan them back to the old one.
    1. Retire the new key once nothing uses it.
- `kms_key_arn` is rejected while the flag is on, because the guard protects only the key this module creates.
- A caller key policy that's unknown at plan time is checked only at apply, after the key policy updates.
- Putting `depends_on` on your call to this module makes the key policy unknown at plan time whenever that dependency has changes, so the guard checks only at apply, after the policy updates. The deletion lookup is also read only at apply in that case, so a key scheduled for deletion isn't caught at plan. Don't use `depends_on` on the module call while the guard is on.
- Turning the flag off, state edits, targeted runs and stale saved plans also bypass the guard.
- `-replace` on `module.kms[0].terraform_data.kms_key_freeze[0]` in the same apply as a key change bypasses it too. The guard is created again from the new values, so the plan and the apply both pass, and the changed values become the new baseline.
- A `terraform destroy` reads the alias too. If a destroy stops after it deleted the alias and you run it again, the second run fails reading `alias/braintrust/<deployment_name>`. Set `enable_kms_key_freeze = false` and destroy again. Better, turn the guard off in an apply before you destroy.
