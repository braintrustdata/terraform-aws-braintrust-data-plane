# Migrating to v8

Upgrade this Terraform module **one major version at a time**. See the [README](README.md#major-versions) for the general upgrade policy, and the [routine upgrade guide](https://docs.braintrust.dev/admin/self-hosting/upgrade/routine) for the standard process of bumping the module version and applying Terraform.

v8 removes the Lambda API path and the hosted-gateway option. Every standard deployment runs the API on ECS and the private AI gateway in your VPC. There is no option to run on Lambda, without a gateway, or on the hosted Braintrust gateway.

Braintrust native inference models still work: the private gateway forwards those requests to the Braintrust gateway, which serves them. Other model calls go from your VPC to the provider.

**Note** - This guide is still growing. Later v8 changes add their own sections.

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

On a stack set up as above that already runs v7.4.0 or later, the upgrade plan should only show:

- The `api_gateway` entry in the `monitoring_contract` output keeps its shape and `enabled = false`; `name` and `stage` become null.
- The `CloudflareProxy` and `GatewayOrigin` origins are removed from the CloudFront distribution. Nothing routed to either on an ECS-mode stack with the private gateway.
- The `<deployment>-APIHandler-Lambdas` IAM policy and the `AWSLambdaVPCAccessExecutionRole` attachment are removed from the `APIHandlerRole`. The role itself stays: API ECS tasks use it.

No API ECS, gateway, Brainstore, database, or Redis resources are replaced.

If your stack runs older Braintrust services than v8 pins (v2.25.0), the plan also moves them to that version. That updates the API ECS and gateway task definitions and the Brainstore launch templates, so the API and gateway services roll and the Brainstore instances are replaced, as in any version upgrade. Budget the time and temporary capacity for that rollout.

CloudFront `/v1/proxy` always routes to the private gateway, never to the API ECS load balancer.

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

## Database address

v8 makes the database module optional. The address of a module-created database moves from `module.database` to `module.database[0]`. A `moved` block keeps that apply in place. Leave `create_database` unset, or set it to `true`, and the instance is not replaced.

## Existing database

`create_database = false` with `existing_postgres_connection` uses a database this module does not create. The module does not import that instance and does not change it. The caller opens the database port for the security groups listed under [Existing Postgres database](README.md#existing-postgres-database). The credentials secret must be in the deployment account and region, and the Terraform identity must be able to read it during plan.

The CloudWatch companion module's RDS alarms still expect a module-owned instance. Leave those alarms off in this mode.

## Rollback

Do not downgrade to v7 after a v8 apply. v7 has no reverse `moved` block for the database, so the plan destroys `module.database[0]` and creates `module.database`. That recreates the RDS instance.

If you roll back anyway, use the v7 gateway defaults (the private gateway). v7 creates the same gateway resources, so nothing gateway-related is replaced. Keep the private gateway through the rollback; switching to the hosted gateway is a separate v7 change.

Do not set `enable_ecs_api = false` on rollback: that recreates APIHandler, AIProxy, a new Function URL hostname, and API Gateway.

For Loop sandboxes:

- **Before step 4**, set `enable_sandbox_service = false` to return Loop to its Lambda sandboxes. Running Firecracker sandboxes lose outbound access, and their chats start fresh Lambda sandboxes.
- **After step 4**, setting `create_loop_runtime_microvm = true` and `enable_sandbox_service = false` creates new Lambda sandbox infrastructure. Sandboxes start fresh.
- **Downgrading to v7** with Loop on Sandbox Service is not supported.
