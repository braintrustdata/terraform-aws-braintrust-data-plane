# Migrating to v8

Upgrade this Terraform module **one major version at a time**. See the [README](README.md#major-versions) for the general upgrade policy, and the [routine upgrade guide](https://docs.braintrust.dev/admin/self-hosting/upgrade/routine) for the standard process of bumping the module version and applying Terraform.

Starting with v8, Loop Runtime runs its sandboxes on Sandbox Service: a private EKS fleet of Firecracker workers in the main VPC. Three flags control the sandbox backend:

| Input | v8 default | Job |
| --- | --- | --- |
| `create_sandbox_service` | `true` | Deploy the Firecracker fleet (EKS cluster, workers and installers) |
| `enable_sandbox_service` | `true` | Run Loop's sandboxes on the fleet; requires `create_sandbox_service` |
| `create_loop_runtime_microvm` | `false` | Create the Lambda MicroVM sandbox infrastructure that v7 always created with Loop |

The flags have no effect while `enable_loop_runtime` is false. Deployments without Loop need no changes.

## Before you upgrade

- **Stacks running Loop on v7 must pin the v7 values before the upgrade.** Otherwise the first v8 apply switches Loop and removes the Lambda MicroVM infrastructure in one apply, while MicroVMs may still be running. See [Migrate from Lambda MicroVMs](#migrate-from-lambda-microvms).
- Run `terraform init -upgrade`. The module requires AWS provider 6.37.0 or later.
- Check the EC2 On-Demand vCPU quota (`L-1216C47A`) in the Region. The fleet starts with one `t3.medium` system node (2 vCPUs) and one worker (8 vCPUs for `c8id.2xlarge`). The node autoscaler adds workers up to 401 nodes, and replacing the worker or system node group briefly runs both copies.
- With an existing VPC (`create_vpc = false`), supply three dedicated private subnets in distinct Availability Zones: `sandbox_service_existing_private_subnet_1_id`, `_2_id` and `_3_id`. Their routes must reach the public internet: the installer downloads Helm from `get.helm.sh`, and Python wheels from `files.pythonhosted.org`.
- Deployments managed by Braintrust Outpost need a bootstrap that grants the Sandbox Service permissions. Bootstraps issued before that grant fail the apply on the installer Lambdas and EKS access entries.

## Fresh start

Enable Loop with the defaults. One apply creates the fleet, and no Lambda sandbox infrastructure is created:

```hcl
enable_loop_runtime = true
```

## Migrate from Lambda MicroVMs

1. **Pin the v7 behavior**, then upgrade to v8 and apply. Nothing changes.

   ```hcl
   create_sandbox_service      = false
   enable_sandbox_service      = false
   create_loop_runtime_microvm = true
   ```

2. **Deploy the fleet beside the MicroVMs.** Loop keeps using Lambda. Check the EKS cluster, the worker node and the installer runs before continuing.

   ```hcl
   create_sandbox_service      = true
   enable_sandbox_service      = false
   create_loop_runtime_microvm = true
   ```

3. **Switch Loop.** New chats use Firecracker. Existing chats start fresh sandboxes; Lambda files and running processes are not migrated. The MicroVM infrastructure is still there, so setting `enable_sandbox_service = false` returns Loop to Lambda without recreating anything.

   ```hcl
   create_sandbox_service      = true
   enable_sandbox_service      = true
   create_loop_runtime_microvm = true
   ```

4. **Remove the MicroVM infrastructure** after running MicroVMs have expired: wait at least `loop_runtime_microvm_maximum_duration_seconds` (8 hours by default) after step 3. Removing the three inputs gives the same result.

   ```hcl
   create_sandbox_service      = true
   enable_sandbox_service      = true
   create_loop_runtime_microvm = false
   ```

## Rollback

- **Before step 4**, set `enable_sandbox_service = false` to return Loop to its Lambda sandboxes.
- **After step 4**, setting `create_loop_runtime_microvm = true` and `enable_sandbox_service = false` creates new Lambda sandbox infrastructure. Sandboxes start fresh.
- **Downgrading to v7** with Loop on Sandbox Service is not supported.
