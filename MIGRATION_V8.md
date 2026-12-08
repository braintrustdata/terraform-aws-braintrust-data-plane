# Migrating to v8

Upgrade this Terraform module **one major version at a time**. See the [README](README.md#major-versions) for the general upgrade policy, and the [routine upgrade guide](https://docs.braintrust.dev/admin/self-hosting/upgrade/routine) for the standard process of bumping the module version and applying Terraform.

v8 removes the Lambda API path and the hosted-gateway option. Every standard deployment runs the API on ECS and the private AI gateway in your VPC. There is no option to run on Lambda, without a gateway, or on the hosted Braintrust gateway.

Braintrust native inference models still work: the private gateway forwards those requests to the Braintrust gateway, which serves them. Other model calls go from your VPC to the provider.

**Note** - This guide is still growing. These sections cover the starting version, the tooling requirement, the IAM move and what the upgrade plan shows so far. Later v8 changes add their own sections.

## Start from v7.3.0 or later

Upgrade to v7.3.0 or a later v7 release, and apply it, before you move to v8. v7.3.0 is the oldest release we support upgrading from. Coming from an older v7 release puts the v7.3.0 changes into the same apply as v8, and we don't support that combination.

## Terraform 1.17 or newer

The root module and the examples require Terraform `>= 1.17.0`, and the module is validated on Terraform 1.17.2. We didn't look for a lower minimum. Child modules under `modules/` keep `>= 1.10.0`.

v7 allows Terraform `>= 1.10.0`, so you can move every pipeline that applies this module to Terraform 1.17 while you're still on v7. Do that first. Then the v8 apply is the only change in that pipeline.

If you run Atlantis or a similar tool, check two settings before you upgrade: the Terraform version the tool runs (for example `terraform_version` in `atlantis.yaml`) and the `required_version` in your own configuration. Either one can still be pinned below 1.17, and either one stops the plan.

### OpenTofu

OpenTofu is still supported. The root module and each example have a `versions.tofu` that requires OpenTofu `>= 1.13`, and OpenTofu reads that file instead of `versions.tf`. We validate the module and the examples with `tofu validate` on OpenTofu 1.13, and that is all. The upgrade test needs Terraform's `state_key`, which OpenTofu doesn't have, so nobody has run an OpenTofu upgrade against mocked or real state. Plan an OpenTofu upgrade on a copy of your state first.

## Before you upgrade

Finish the v7 ECS cutover first. Your current v7 stack must run `enable_ecs_api = true` (the v7 default) and the private gateway, which is also the v7 default, so omitting all four of these is fine:

```hcl
create_ai_gateway             = true
enable_ai_gateway             = true
use_private_ai_gateway_origin = true
use_global_ai_gateway_origin  = false
```

Confirm with a v7 `terraform plan` that shows no changes before you bump the module.

Do **not** upgrade a stack that still sets `enable_ecs_api = false`. Cut over on v7 using [MIGRATION_V7.md](MIGRATION_V7.md), confirm traffic is healthy, then upgrade.

Before that cutover, move any `APIHandler` and `AIProxy` entries in `service_extra_env_vars` to `braintrust_api_extra_env_vars` (API ECS) or `ai_gateway_extra_env_vars` (gateway). API ECS and the gateway don't read the Lambda keys, so settings left there stop applying when traffic moves to ECS.

A stack on the hosted gateway (`use_global_ai_gateway_origin = true`), with no gateway, or with a private gateway that is built but not enabled must switch to the private gateway on v7 first. Set the values above (or remove them to take the defaults), apply, and confirm model traffic is healthy. The switch creates the gateway ECS service and its internal ALB, which add AWS charges, and moves CloudFront `/v1/proxy`, `GATEWAY_URL` and Loop onto it. Terraform waits for the gateway ECS service to reach steady state before callers move.

If you skip that step, a stack that still sets `use_global_ai_gateway_origin` fails the v8 plan with `Unsupported argument`. Removing the input instead makes the v8 upgrade apply do the switch too, which we don't support.

## Remove these inputs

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

## What changes on apply

The upgrade plan from v7.3.0 or later shows the kinds of change below. Treat anything outside these lists as a reason to stop.

### The Lambda API path and the hosted gateway are removed

On a stack set up as above, the plan shows:

- The `api_gateway` entry in the `monitoring_contract` output keeps its shape and `enabled = false`; `name` and `stage` become null.
- The `CloudflareProxy` and `GatewayOrigin` origins are removed from the CloudFront distribution. Nothing routed to either on an ECS-mode stack with the private gateway.
- The `<deployment>-APIHandler-Lambdas` IAM policy and the `AWSLambdaVPCAccessExecutionRole` attachment are removed from the `APIHandlerRole`. The role itself stays: API ECS tasks use it.

No API ECS, gateway, Brainstore, database, or Redis resources are replaced.

If your stack runs older Braintrust services than v8 pins (v2.26.0), the plan also moves them to that version. That updates the API ECS and gateway task definitions and the Brainstore launch templates, so the API and gateway services roll and the Brainstore instances are replaced, as in any version upgrade. Budget the time and temporary capacity for that rollout.

CloudFront `/v1/proxy` always routes to the private gateway, never to the API ECS load balancer.

### IAM moves into `modules/iam`

v8 moves the module's IAM into a child module, `modules/iam`, so that a security team can later run it on its own. Managed stacks keep the same roles, names, trust documents, permissions and physical resources. The root module's `moved_state.tf` has a `moved` block for each resource, so these moves update state and nothing in AWS. The plan shows them as moves with no change. They don't republish a Lambda function, register a task definition revision or rerun the database migration.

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
| Quarantine invoke role | `<deployment_name>-QuarantineInvokeRole` | `module.services_common.aws_iam_role.quarantine_invoke_role[0]` | `module.iam.aws_iam_role.quarantine_invoke[0]` |
| Quarantine function role | `<deployment_name>-QuarantineFunctionRole` | `module.services_common.aws_iam_role.quarantine_function_role[0]` | `module.iam.aws_iam_role.quarantine_function[0]` |
| AutomationCron role | `<deployment_name>-AutomationCronRole` | `module.services[0].aws_iam_role.automation_cron_role` | `module.iam.aws_iam_role.automation_cron[0]` |
| BillingCron role | `<deployment_name>-BillingCronRole` | `module.services[0].aws_iam_role.billing_cron` | `module.iam.aws_iam_role.billing_cron[0]` |
| CatchupETL role | `<deployment_name>-CatchupETLRole` | `module.services[0].aws_iam_role.catchup_etl` | `module.iam.aws_iam_role.catchup_etl[0]` |
| Database migration role | `<deployment_name>-MigrateDatabaseFunctionRole` | `module.services[0].aws_iam_role.migrate_database` | `module.iam.aws_iam_role.migrate_database[0]` |
| Default role | `<deployment_name>-DefaultRole` | `module.services[0].aws_iam_role.default_role` | `module.iam.aws_iam_role.default[0]` |
| Quarantine pruner role | `<deployment_name>-QuarantinePrunerRole` | `module.services[0].aws_iam_role.quarantine_pruner_role[0]` | `module.iam.aws_iam_role.quarantine_pruner[0]` |
| Quarantine warmup role | `<deployment_name>-QuarantineWarmupRole` | `module.services[0].aws_iam_role.quarantine_warmup[0]` | `module.iam.aws_iam_role.quarantine_warmup[0]` |

The shared API and Brainstore roles keep `ignore_changes = [name]`, so a stack with an older physical role name keeps it.

The gateway Terraform files also split into `security-groups.tf` and `cloudwatch.tf` inside `modules/gateway-ecs`. That's a file move only, and no addresses change.

### Braintrust service versions

The module pins Braintrust service versions, so if your v7 release pins an older version than this one, the upgrade also moves your services. Expect new task definition revisions for the API ECS services and the gateway, new Lambda versions, a Brainstore instance refresh and that version's database migrations. These aren't part of the IAM moves. To keep them out of the v8 apply, set the `*_version_override` inputs to the version you run now, as [MIGRATION_V7.md](MIGRATION_V7.md#v730-iam-ownership-tag) describes, and remove them in a later apply.

## Quarantine proxy URL

The AI Proxy Function URL fallback is gone. API ECS sets `QUARANTINE_PROXY_URL` from, in order:

1. `quarantine_proxy_url`, if set.
2. The quarantine PrivateLink endpoint, when `use_private_gateway_quarantine_proxy` creates it.
3. `https://<cloudfront-domain>/v1/proxy`, which CloudFront serves from the private gateway.

This is the same selection a v7 ECS-mode stack already uses.

## External EKS

External EKS deployments never used these inputs. Remove them from the module block if present. Helm still owns the API and gateway.

## Loop Runtime sandboxes

Starting with v8, Loop Runtime runs its sandboxes on Sandbox Service: a private EKS fleet of Firecracker workers in the main VPC. Three flags control the sandbox backend:

| Input | v8 default | Job |
| --- | --- | --- |
| `create_sandbox_service` | `true` | Deploy the Firecracker fleet (EKS cluster, workers and installers) |
| `enable_sandbox_service` | `true` | Run Loop's sandboxes on the fleet; requires `create_sandbox_service` |
| `create_loop_runtime_microvm` | `false` | Create the Lambda MicroVM sandbox infrastructure that v7 always created with Loop |

The flags have no effect while `enable_loop_runtime` is false. Deployments without Loop need no changes.

### Before you upgrade a stack with Loop

- **Stacks running Loop on v7 must pin the v7 values before the upgrade.** Otherwise the first v8 apply switches Loop and removes the Lambda MicroVM infrastructure in one apply, while MicroVMs may still be running. See [Migrate from Lambda MicroVMs](#migrate-from-lambda-microvms).
- The module requires AWS provider 6.37.0 or later. Run `terraform init -upgrade`.
- Check the EC2 On-Demand vCPU quota (`L-1216C47A`) in the Region. The fleet starts with one `t3.medium` system node (2 vCPUs) and one worker (8 vCPUs for `c8id.2xlarge`). The node autoscaler adds workers up to 401 nodes, and replacing the worker or system node group briefly runs both copies.
- With an existing VPC (`create_vpc = false`), supply three dedicated private subnets in distinct Availability Zones: `sandbox_service_existing_private_subnet_1_id`, `_2_id` and `_3_id`. Their routes must reach the public internet: the installer downloads Helm from `get.helm.sh`, and Python wheels from `files.pythonhosted.org`.
- Deployments managed by Braintrust Outpost need a bootstrap that grants the Sandbox Service permissions. Bootstraps issued before that grant fail the apply on the installer Lambdas and EKS access entries.

### Fresh start

Enable Loop with the defaults. One apply creates the fleet, and no Lambda sandbox infrastructure is created:

```hcl
enable_loop_runtime = true
```

### Migrate from Lambda MicroVMs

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

3. **Switch Loop.** New chats use Firecracker. Existing chats start fresh sandboxes; Lambda files and running processes are not migrated. Running MicroVMs keep their outbound path through Loop until step 4 removes them. The MicroVM infrastructure is still there, so setting `enable_sandbox_service = false` returns Loop to Lambda without recreating anything.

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

## Rollback

**Rolling back to v7 after the v8 apply isn't supported.** v7 has no `moved` blocks for the `module.iam` addresses. A v7 plan on v8 state destroys the moved IAM at the new addresses and creates it again at the old ones.

The create runs while the role still exists, because the destroy of the new address hasn't finished. AWS rejects a second role with the same name, so the apply will likely fail partway with `EntityAlreadyExists` and need a second apply once the destroys complete. The recreated roles also have new unique IDs. Until the second apply succeeds, you can expect:

- RDS enhanced monitoring stops, because the monitoring role is missing or has no policy attachment.
- ECS tasks can't pull secrets, so new API and gateway tasks fail to start and replacements stall.
- The gateway task loses the credentials it uses to assume roles in your account, so Bedrock calls through the gateway fail.
- The Brainstore deployment waiter can't start a rollout.
- The shared API role, which API ECS tasks use, loses its S3, KMS and export permissions until its policies are attached again.
- Running Brainstore instances lose access to their secrets, buckets and keys. Their instance profile and role are deleted, and the recreated role has a new unique ID, so the credentials they hold stop working. Plan on replacing the instances, because new ones can't start while the role or profile is missing.
- The Lambda functions that run as a recreated role lose log and VPC access.

A recreated role also breaks policies that you own. A policy that names one of these roles as a principal stores the role's unique ID when you save it, so it stops matching once the role has a new ID. That covers trust policies on roles in your accounts, such as the export roles you list in `s3_export_assume_role_arns`, and bucket and KMS key policies, including the ones on a bucket or key you supply yourself. The second apply doesn't touch them. You have to save each of them again.

We won't ship a v7.x patch that reverses the moves.

If an apply fails partway, fix the cause and apply v8 again. Don't pin v7. Before you upgrade, back up your state and confirm that the state backend has versioning turned on.

Restoring a v7 state backup doesn't get you back either. The v8 apply creates newer task definition and launch template versions. A restored v7 state doesn't know about them, so they stay in AWS outside state. Cleaning that up needs separately reviewed manual work. Don't treat a state restore as a rollback procedure.

You can still move Loop back to its Lambda sandboxes on v8, using the steps in [Migrate from Lambda MicroVMs](#migrate-from-lambda-microvms):

- **Before step 4**, set `enable_sandbox_service = false` to return Loop to its Lambda sandboxes. Running Firecracker sandboxes lose outbound access, and their chats start fresh Lambda sandboxes.
- **After step 4**, setting `create_loop_runtime_microvm = true` and `enable_sandbox_service = false` creates new Lambda sandbox infrastructure. Sandboxes start fresh.

## If you call a child module directly

The database, Brainstore deployment, API ECS, gateway ECS, services and Brainstore EC2 modules no longer create the resources in the table above, and `services-common` no longer creates any IAM. The root module passes each role in to the module that uses it, and you must do the same if you call one of these modules yourself. `services-common` uses no role, so it takes none.

New required inputs, each taking the matching output of `modules/iam`:

| Module | New required inputs |
| --- | --- |
| `database` | `monitoring_role_arn` |
| `brainstore-deployment` | `waiter_role_arn` |
| `api-ecs` | `task_execution_role_arn` |
| `gateway-ecs` | `task_execution_role_arn`, `task_role_arn` |
| `services` | `automation_cron_role_arn`, `billing_cron_role_arn`, `catchup_etl_role_arn`, `migrate_database_role_arn`. Also `quarantine_pruner_role_arn` and `quarantine_warmup_role_arn`, which default to `null`. Set each when its feature is on. |
| `brainstore-ec2` | `instance_profile_arn`, replacing `brainstore_iam_role_name`. The module no longer creates the instance profile or the Redis secret policy. |

Removed inputs, which now belong to `modules/iam` or are gone:

| Module | What they were | Removed inputs |
| --- | --- | --- |
| `database`, `brainstore-deployment`, `api-ecs`, `gateway-ecs` | Permissions boundary | `permissions_boundary_arn` |
| `api-ecs`, `gateway-ecs` | KMS keys for secrets that a policy reads | `custom_ca_bundle_kms_key_arn`, `brainstore_license_key_kms_key_arn` |
| `gateway-ecs` | Gateway policy settings | `bedrock_assume_role_arns`, `diagnostics_transcript_log_group_name` |
| `gateway-ecs` | Bucket ARNs that gateway policies name | `brainstore_s3_bucket_arn`, `brainstore_s3_bucket_kms_key_arn` |
| `services` | Permissions boundary | `permissions_boundary_arn` |
| `services-common` | Permissions boundary | `permissions_boundary_arn` |
| `services-common` | Role trust settings | `eks_cluster_arn`, `eks_namespace`, `enable_eks_pod_identity`, `enable_eks_irsa`, `enable_ecs`, `override_api_iam_role_trust_policy`, `override_brainstore_iam_role_trust_policy` |
| `services-common` | Settings that add or change role policies | `api_ecs_enable_execute_command`, `enable_brainstore_ec2_ssm`, `diagnostics_transcript_log_group_name`, `service_additional_policy_arns`, `brainstore_additional_policy_arns`, `brainstore_enable_export`, `s3_export_assume_role_arns` |
| `services-common` | Bucket and database ARNs that policies name | `database_secret_arn`, `brainstore_s3_bucket_arn`, `brainstore_s3_bucket_kms_key_arn`, `code_bundle_s3_bucket_arn`, `lambda_responses_s3_bucket_arn`, `attachment_s3_bucket_arn`, `attachment_s3_bucket_kms_key_arn`, `external_attachment_s3_bucket_arns`, `external_attachment_s3_bucket_kms_key_arns` |
| `services-common` | Secret ARNs that policies name | `brainstore_license_key_secret_arn`, `brainstore_license_key_kms_key_arn`, `brainstore_custom_ca_bundle_secret_arn`, `brainstore_custom_ca_bundle_kms_key_arn` |
| `services-common` | Keyring secret ARNs that the Brainstore policy names | `function_secret_arn`, `service_token_secret_arn`. Pass them to `modules/iam` as `function_secret_keys = { secret_arn = ... }` and `service_token_secret_keys = { secret_arn = ... }`. |

Each `modules/iam` output waits only for the policies of its own role, so the consumer still waits for the permissions it needs.

Removed outputs. `services-common` no longer creates these roles, so its outputs for them are gone. Read the matching `modules/iam` output instead:

| Module | Removed output | Replacement in `modules/iam` |
| --- | --- | --- |
| `services-common` | `api_handler_role_arn` | `api_handler_role_arn` |
| `services-common` | `api_handler_role_name` | `role_names["api_handler"]`. This is the default name. A live role can keep an older physical name, so take the name from the ARN output if you need the live one. |
| `services-common` | `brainstore_iam_role_arn` | `brainstore_role_arn` |
| `services-common` | `brainstore_iam_role_name` | `brainstore_instance_profile_arn`, which now carries the wait for the Brainstore policies. `role_names["brainstore"]` gives the default role name. A live role can keep an older physical name, so take the name from `brainstore_role_arn` if you need the live one. |
| `services-common` | `quarantine_invoke_role_arn` | `quarantine_invoke_role_arn` |
| `services-common` | `quarantine_function_role_arn` | `quarantine_function_role_arn` |

**Note** - The `moved` blocks live in the root module's `moved_state.tf`, and Terraform applies them only to the root module's own addresses. If you call a child module directly, your state has the old addresses and the root blocks don't reach them. Add your own `moved` blocks that map each old address to wherever you create the resource now, or the next apply destroys and recreates it. The root module's `moved_state.tf` is the complete list of addresses to move. The table above has one row per role, but each role also has policies and attachments that need their own blocks.
