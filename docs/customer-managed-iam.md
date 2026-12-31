# Customer-managed IAM

For when your security team wants to own the roles

By default, the data-plane module creates and manages every IAM role, policy and instance profile that it needs (`create_iam = true`). Some security teams would rather create that IAM themselves, review each policy, and keep the deployment pipeline from writing IAM at all. This guide covers how to set that up.

You can get there in two ways. Either way, your security team runs `modules/iam` on its own with `iam_owner = "customer"`, and the data plane looks the roles up with `create_iam = false`.

- **A new stack** uses customer-managed IAM from its first apply. See [Start a new stack](#start-a-new-stack).
- **An existing v8 stack** moves over in phases, keeping both sets of IAM until you retire the managed one. See [Migrate an existing stack](#migrate-an-existing-stack).

With `create_iam = false`, the module creates no IAM, no S3 bucket policies and no Lambda permissions. Your security team owns those, and the data plane still manages everything else.

**Note** - Finish the [v7 → v8 upgrade](../MIGRATION_V8.md) with managed IAM before you take either path. Don't change `create_iam` or set `iam_migration_phase` in the upgrade apply.

## Start a new stack

1. Have your security team apply the [standalone IAM configuration](#standalone-iam-configuration). It uses the same module version and the same policy-shaping inputs that you set on the data plane.
1. Work through [Before you apply](#before-you-apply).
1. Set `create_iam = false` in the data-plane configuration, pass the same `override_iam_names` map, or exact references in `existing_iam`, and apply.

```hcl
create_iam = false
```

The [external IAM example](../examples/braintrust-data-plane-external-iam) shows a full configuration. A new external stack needs a supplied main VPC and, with quarantine, a supplied quarantine VPC. External mode also rejects some features and inputs, which [What external mode rejects](#what-external-mode-rejects) lists.

`create_iam` is fixed once the stack has applied. [What stops you from converting a stack](#what-stops-you-from-converting-a-stack) explains why. If the first apply went out with the wrong value, see [If you forgot `create_iam = false`](#if-you-forgot-create_iam--false).

## Migrate an existing stack

This moves a running v8 stack from module-managed IAM to IAM that your security team creates, without rebuilding the stack. You can't just flip `create_iam`, because that deletes the roles your running tasks, instances and functions are using. So the migration runs in phases, which you select with `iam_migration_phase`.

1. **Security creates the customer IAM** next to the managed IAM, under different names.
1. **`validate`** checks the customer IAM while workloads keep using the managed roles.
1. **`cutover`** switches workloads to the customer roles. The managed roles stay, so you can roll back.
1. **`handoff`** moves the S3 bucket policies, Lambda permissions, KMS key policy and S3 endpoint policies to security's state.
1. **`retired`**, with `create_iam = false`, deletes the managed IAM.

`create_iam` stays `true` until the last step. The table below shows what each phase selects.

| Phase | `create_iam` | Workloads use | Managed IAM | KMS key and S3 endpoint policies | S3 bucket policies and Lambda permissions |
| --- | --- | --- | --- | --- | --- |
| `null` (default) | `true` | Managed roles | Kept | Module writes them | Module writes them |
| `validate` | `true` | Managed roles | Kept | Module writes them | Module writes them |
| `cutover` | `true` | Customer roles | Kept | Left as they are | Module writes them |
| `handoff` | `true` | Customer roles | Kept | Security | Security |
| `handoff_rollback` | `true` | Managed roles | Kept | Security | Security |
| `retired` | `false` | Customer roles | Deleted | Security | Security |

**Note** - Retirement is one-way. Once the managed IAM is deleted, going back to module-managed IAM isn't supported.

**Note** - `handoff_rollback` is only for after the state removal in [step 4](#4-hand-off-resource-policies). Before that, it would delete the bucket policies and Lambda permissions, just like `handoff`.

### Before you start

- The stack runs v8 at a module release that has `iam_migration_phase`, with managed IAM, and its last plan is clean.
- The data-plane configuration and security's standalone call pin the same module version for the whole migration. Don't upgrade the module partway through, because the input hash and the role lookups assume both sides render the same policies.
- The stack doesn't use any of the features below. The migration doesn't support them yet, and the plan fails with `IAM migration validation doesn't support EKS trust, Loop or its CA key, Flow Logs, Brainstore ECS, remote support or quarantine PrivateLink.`
  - External EKS and the EKS trust inputs: `use_deployment_mode_external_eks`, `enable_eks_pod_identity`, `enable_eks_irsa`, `existing_eks_cluster_arn` and `eks_namespace`.
  - Loop: `enable_loop_runtime`, `create_loop_runtime_sandbox_ca_key` and `existing_loop_runtime_sandbox_ca_kms_key`.
  - Module-managed Flow Logs: `main_vpc_flow_log` and `quarantine_vpc_flow_log`.
  - Brainstore on ECS: `enable_brainstore_burst_readers`, `enable_brainstore_ecs_readers`, `enable_brainstore_ecs_fast_readers` and `enable_brainstore_dedicated_compute`.
  - Remote support: `enable_braintrust_support_logs_access` and `enable_braintrust_support_shell_access`.
  - Quarantine PrivateLink: `use_private_gateway_quarantine_proxy` in public mode and `create_quarantine_api_access` in private mode.
- Module-managed main and quarantine VPCs are fine. They stay in the data-plane state at the same addresses, and the stack keeps them after retirement. Only a new external stack needs supplied VPCs.
- The inputs that put IAM content on the data-plane side move to security's call. These are `permissions_boundary_arn`, `override_api_iam_role_trust_policy`, `override_brainstore_iam_role_trust_policy`, `service_additional_policy_arns`, `brainstore_additional_policy_arns`, `s3_export_assume_role_arns`, `ai_gateway_bedrock_assume_role_arns` and `ai_gateway_bedrock_inference_profiles`. Security sets the same values in step 1, so the customer roles get the same permissions. You remove them from the data plane at retirement, because external mode rejects them.
- The principal that applies the data plane can pass the customer roles. The cutover passes new role ARNs to ECS, Lambda, EventBridge Scheduler, EC2 and RDS, so it needs `iam:PassRole` on each of them with the right `iam:PassedToService`, plus `iam:GetRole` and `iam:GetInstanceProfile` for the lookups. Deployer policies are often scoped by a name prefix such as `<deployment_name>-*`. Either pick customer names that the deployer can pass, or grant the exact new ARNs. Either way, make sure the deployer can't modify the customer IAM.
- If you set `permissions_boundary_arn`, check that the boundary allows the customer role names too. The API and warmup roles pass the quarantine function role, and a boundary that scopes `iam:PassRole` by the managed prefix blocks that.
- You can pause every data-plane deployment, and run Terraform by hand with the Terraform version that your pipeline uses.
- Both configurations use one exact module release for the whole migration, and from the cutover on your pipeline can enforce that. It can also allow only the phase you've reached, plus the reviewed transitions and rollbacks from it, and apply only the saved plan it checked. An older release doesn't know about `iam_migration_phase`, and an ordinary managed configuration after the handoff would put workloads back on the managed roles and rewrite the policies.
- With quarantine on, you've confirmed with Braintrust that your Braintrust API version creates quarantine functions under the role that the data plane selects. An API that reuses existing functions would keep running them as the managed role.
- [`uv`](https://docs.astral.sh/uv/) is installed, so you can run `scripts/check-iam-migration-state`. Copy the script from the release tag that your module is pinned to. It reads state snapshots and plan JSON offline. It never calls AWS, runs Terraform, writes state or generates HCL.
- You've planned the cutover like any deployment that replaces every task and instance. ECS rolls every task, every Brainstore fleet refreshes, the Lambda functions update and, with quarantine, the warmup function runs again.

The commands below assume that you call the data plane as `module "braintrust-data-plane"`, like the examples do.

### 1. Create the customer IAM

Security applies the [standalone IAM configuration](#standalone-iam-configuration) next to the managed IAM. It's the same call as for a new stack, with three differences.

- **Distinct names.** The managed copies already hold the default names, and IAM names are unique across the account whatever their path. Override the name of every role that this stack uses, the Brainstore instance profile and the managed API handler policy, plus the quarantine policy when quarantine is on. Without the overrides, the apply fails with `EntityAlreadyExists`.
- **The actual quarantine VPC.** With quarantine on, set `existing_quarantine_vpc_id` to the quarantine VPC that this stack uses, including one the module created. The data plane's `quarantine_vpc_id` output has it. The input hash covers it, so a missing or different value fails validation.
- **The IAM content inputs** listed above, with the values that the data plane sets today. `validate` can't catch a missing or different value here. These inputs aren't part of the input hash, and the data plane's lookups don't receive them. A `permissions_boundary_arn` or `s3_export_assume_role_arns` that security leaves out passes step 2 and only shows up after the cutover, as a role without its boundary or as `AccessDenied`. Have someone compare each of these values across the two configurations before the cutover.

The name overrides look like this. Add one entry for every key in [Role keys](#role-keys) that this stack uses.

```hcl
override_iam_names = {
  "role.api_handler"              = { name = "example-customer-api" }
  "role.brainstore"               = { name = "example-customer-brainstore" }
  # ...the rest of this stack's role keys
  "instance_profile.brainstore"   = { name = "example-customer-brainstore" }
  "policy.api_handler"            = { name = "example-customer-api-policy" }
  "policy.api_handler_quarantine" = { name = "example-customer-api-quarantine-policy" }
}
```

The two `policy.*` keys accept only `name`, and only security's call (`iam_owner = "customer"`) uses them. Leave out `policy.api_handler_quarantine` when quarantine is off. The data plane accepts the same map and ignores the policy keys, so pass the identical map to both.

Before the cutover, look for access outside this module that names the managed roles. Examples are a key policy on your own `kms_key_arn` key, statements in `additional_kms_key_policies`, policies on buckets you supply, cross-account trust, and conditions on `aws:PrincipalArn`. Add the customer roles next to the managed roles and keep both until retirement. If `enable_kms_key_freeze` is on, a change to `additional_kms_key_policies` fails the plan, so turn the guard off in a reviewed apply, make the change, and turn it back on, all before the cutover. The module's own resource policies don't need this, because its KMS key policy grants the account root and AWS services, its bucket policies only deny insecure transport, and its Lambda permissions name EventBridge.

### 2. Validate

Set the phase and the same name overrides that security used.

```hcl
iam_migration_phase = "validate"

override_iam_names = {
  # The same map as security's call
}
```

Plan, and expect no resource changes. The module looks up each customer role and the instance profile and runs every check in [What the module checks](#what-the-module-checks), so a wrong owner tag, path, account, profile membership, region or input hash fails the plan and names the role. Fix it on whichever side is wrong and plan again. [If the plan fails on the region or inputs hash](#if-the-plan-fails-on-the-region-or-inputs-hash) walks through a hash mismatch. Applying a clean `validate` plan changes nothing in AWS.

The plan also tells you whether the live S3 bucket policies still match what the module writes. If it updates one, someone edited it outside Terraform, and the cutover apply would overwrite that edit. Stop and reconcile it first. From here until security finishes its imports in step 4, don't edit the bucket policies, the KMS key policy or the S3 endpoint policies by hand. A rollback to `validate` rewrites the KMS key and endpoint policies from the module's configuration, so an edit made in between can be lost.

### 3. Cut over workloads

Set `iam_migration_phase = "cutover"`, then plan and compare the plan with the table below.

| What you see | Why |
| --- | --- |
| The API and gateway ECS task definitions get new revisions | Their task and execution roles switch to the customer roles |
| The Lambda functions update, including MigrateDatabaseFunction and the Brainstore deployment function | Their execution roles switch |
| The database migration invocation runs again, and the migration alias moves to the new version | MigrateDatabaseFunction publishes a new version |
| The Scheduler schedules update | Their invocation roles switch |
| The Brainstore launch templates get a new version, and the Brainstore deployment invocations run again | The instance profile switches, so each fleet refreshes |
| The database updates in place, when the module created it | The Enhanced Monitoring role switches |
| The quarantine warmup invocation runs again, with quarantine on | Warmup is invoked with the customer role before the API switches to it |
| The ECS services, the Brainstore Auto Scaling groups and the `terraform_data` records for the Brainstore deployment and the database migration update in place | They pick up the new task definition revisions, launch template versions and invocation IDs |
| `terraform_data.iam_cutover[0]` is created | It records the cutover, and retirement requires it |

Nothing under `module.iam` changes. The KMS key, the S3 endpoints, the bucket policies and the Lambda permissions show no changes either. From this phase on, the module stops writing the KMS key policy and the S3 endpoint policies and leaves them as they are. With `enable_kms_key_freeze` on, the guard keeps protecting the key and its alias but stops covering the key policy at the same point, so nothing in Terraform blocks a key policy edit until security imports it in step 4. Stop if the plan destroys or replaces anything beyond the rows above, or changes anything under `module.iam`.

Keep the Braintrust service versions unchanged in this apply, so the migration invocation only runs migrations that have already run. It's skipped when `invoke_database_migrations = false`.

Make the plan with `terraform plan -out=cutover.tfplan` and review that file. It must not change any bucket policy or Lambda permission. If you can, run it with the restricted credentials described in step 4, so a policy write fails instead. Apply exactly that plan, and keep the plan and the apply output. Then record the customer identities. Retirement compares this readback with a second one, so it has to come from the rollout, not from later. For each role, record its `Arn` and `RoleId` (`aws iam get-role`), and for the instance profile, its `Arn`, `InstanceProfileId` and the `RoleId` of its role (`aws iam get-instance-profile`). Also record a SHA-256 that covers each role's trust policy, boundary, inline and attached policy documents and their versions, plus the deployer's permissions and the revision of security's IAM configuration. [Step 5](#5-retire-managed-iam) shows where these go.

Then verify the rollout before going any further.

- The ECS services reach steady state and the old tasks are gone.
- Every Brainstore fleet has refreshed, the writers included. The writer and AutomationWriter pools refresh asynchronously, so a finished apply doesn't mean they're done.
- API reads and writes, ingest, background work and gateway inference work.
- With quarantine on, both new and existing quarantined functions run, inline and bundled.
- Each enabled scheduled job delivers under its customer role. With `enable_scheduled_jobs = false`, AutomationCron, BillingCron and CatchupETL stay disabled, so check only their role wiring and don't enable them for the test. The pruner has its own flag.
- RDS Enhanced Monitoring still reports, when the module created the database.

**To roll back**, set `iam_migration_phase = "validate"` and apply. Workloads return to the managed roles and `terraform_data.iam_cutover` is removed. The module writes the KMS key policy and the S3 endpoint policies from its configuration again. A rollback, or a failed rollout, invalidates the identity record above. Record a new one on the next cutover.

### 4. Hand off resource policies

Now security takes over the policy objects that the module writes.

- The S3 bucket policies on the code bundle and Lambda responses buckets, and on the Brainstore bucket when the module created it.
- The EventBridge invoke permissions on AutomationCron, BillingCron and CatchupETL, and on the quarantine pruner with `enable_quarantine_pruner`.
- The KMS key policy and the S3 gateway endpoint policies.

The bucket policies and Lambda permissions are resources of their own, so they leave the data-plane state. The KMS key and the endpoints stay in the data-plane state, and only their policies move, through standalone policy resources in security's configuration.

The order matters. With `iam_migration_phase = "handoff"`, the module drops the bucket policies and Lambda permissions from its configuration. If they're still in state, Terraform plans to delete them, and `DeleteBucketPolicy` removes the whole policy, including any statements that security wrote. So you take them out of state first, then prove that the plan is clean.

1. Pause every writer. Lock the data-plane pipeline and make sure security isn't applying either. For the window, use data-plane credentials that can't write these policies: deny `s3:PutBucketPolicy` and `s3:DeleteBucketPolicy` on the buckets, `lambda:AddPermission` and `lambda:RemovePermission` on the functions, `kms:PutKeyPolicy`, `kms:ScheduleKeyDeletion` and `kms:DisableKey` on the key, and `ec2:ModifyVpcEndpoint` and `ec2:DeleteVpcEndpoints` on the S3 endpoints. A mistaken apply then fails instead of rewriting a policy.
1. Set `iam_migration_phase = "handoff"` in the data-plane configuration. Don't plan or apply yet.
1. Save the state and record the backend identity. The helper compares the backend type, a digest of the backend configuration and the workspace with the working directory's `.terraform` metadata. That catches a wrong working directory, but it can't prove where a snapshot came from, so have a reviewer confirm the backend, workspace and deployment independently, and note the state's `lineage` and `serial`. The digest is the SHA-256 of the backend configuration as compact JSON with sorted keys. The `jq` version below matches the helper for ordinary backend settings, meaning ASCII strings, booleans and whole numbers. If you set `TF_DATA_DIR`, read the file from there.

   ```bash
   terraform state pull > before.tfstate
   jq '.lineage, .serial' before.tfstate
   backend_digest=$(jq -cS '.backend.config' .terraform/terraform.tfstate | tr -d '\n' | shasum -a 256 | cut -d ' ' -f 1)
   ```

   The snapshots can contain secrets, so store them like the state itself.

1. Inventory the state. Use `--module-prefix ""` when the data plane is your root module.

   ```bash
   ./check-iam-migration-state \
     --before before.tfstate \
     --module-prefix module.braintrust-data-plane \
     --working-directory . \
     --backend-type s3 \
     --backend-config-sha256 "$backend_digest" \
     --workspace default \
     > handoff-report.json
   ```

   It writes a JSON report. `removals` lists each binding to take out of state, with its remote ID. `retained_inline_policy_resources` lists the KMS key and S3 endpoints whose policies move but which stay in state. The helper fails if the state has a bucket policy or Lambda permission that it doesn't know about, or is missing one it expects.

1. Remove exactly the addresses in `removals`, in one command. Take them from the report rather than typing them, and run it with `-dry-run` first.

   ```bash
   jq -r '.removals[].address' handoff-report.json | xargs terraform state rm -dry-run
   ```

   The dry run must print `Would remove` once for every address in `removals`, and nothing else. Check that before going on. `terraform state rm` skips an address that matches nothing, as long as another address matches, and it still exits 0, so a missing line means that binding would stay in state.

   The full set is below. The Brainstore bucket policy and the quarantine pruner permission are there only when the stack has them.

   ```text
   module.braintrust-data-plane.module.storage.aws_s3_bucket_policy.brainstore[0]
   module.braintrust-data-plane.module.storage.aws_s3_bucket_policy.code_bundle_bucket[0]
   module.braintrust-data-plane.module.storage.aws_s3_bucket_policy.lambda_responses_bucket[0]
   module.braintrust-data-plane.module.services[0].aws_lambda_permission.allow_automation_cron_eventbridge[0]
   module.braintrust-data-plane.module.services[0].aws_lambda_permission.allow_billing_cron_eventbridge[0]
   module.braintrust-data-plane.module.services[0].aws_lambda_permission.allow_eventbridge[0]
   module.braintrust-data-plane.module.services[0].aws_lambda_permission.allow_quarantine_pruner_eventbridge[0]
   ```

   Right before you run it for real, check that `terraform state pull | jq '.lineage, .serial'` still shows the values you noted. Then run the same command without `-dry-run`. Remove everything in one command, not one command per address. The helper can check a removal split across several commands only when it has a snapshot from after each one, which the recovery steps below take care of.

   **Note** - Never remove the KMS key or the S3 endpoints. They're the resources themselves, not their policies, and the data plane keeps managing them.

1. Save the new state and make a fresh plan.

   ```bash
   terraform state pull > after.tfstate
   terraform plan -out=handoff.tfplan
   terraform show -json handoff.tfplan > handoff.json
   ```

   The plan must show no changes. Its JSON can still list drift, because Terraform records every attribute that changed on refresh, even ones that don't affect the plan, such as the database's latest restorable time. The helper allows that. It rejects drift on the ownership markers, anything under `module.iam`, the bucket policies, the Lambda permissions, the KMS key and the S3 endpoints, and fails with `Plan contains drift on a protected resource`. If you see that, someone changed one of them outside Terraform. Keep the writers paused and reconcile it before going on.

1. Check the removal and the plan together.

   ```bash
   ./check-iam-migration-state \
     --before before.tfstate \
     --after after.tfstate \
     --handoff-plan handoff.json \
     --module-prefix module.braintrust-data-plane \
     --working-directory . \
     --backend-type s3 \
     --backend-config-sha256 "$backend_digest" \
     --workspace default
   ```

   Expect `"postcheck_passed": true` and `"handoff_plan_passed": true`. **Don't apply `handoff.tfplan`.** It has no changes, and it's evidence. Keep `before.tfstate`, `after.tfstate` and `handoff.json`, with their SHA-256 hashes, because retirement checks them again.

1. Security imports the policies into its own state, with each document copied exactly from the live object. The helper's report has the bucket names, function names, key ID and endpoint IDs. The import IDs are listed below.

   | Object | Resource type | Import ID |
   | --- | --- | --- |
   | Bucket policy | `aws_s3_bucket_policy` | The bucket name |
   | EventBridge invoke permission | `aws_lambda_permission` | `<function name>/AllowEventBridgeInvoke` |
   | KMS key policy | `aws_kms_key_policy` | The key ID |
   | S3 endpoint policy | `aws_vpc_endpoint_policy` | The endpoint ID |

   For example, for the code bundle bucket,

   ```hcl
   import {
     to = aws_s3_bucket_policy.code_bundle
     id = "<code bundle bucket name>"
   }
   ```

   Security's plan must show only the imports, with no policy updates. If it wants to change a document, fix the copy, not the live policy. Security's credentials for the import shouldn't be able to write these policies either.

1. After the import, read each policy back and compare it with the copy. Plan both configurations. Security's plan and the data-plane plan must both show no changes.
1. Unlock the pipeline. Later data-plane deployments keep `iam_migration_phase = "handoff"`, and their plans no longer touch the policies.

If `terraform state rm` fails, the post-check fails, or you aren't sure what happened, keep the writers paused. Don't plan, apply or push state. Pull the current state and compare it offline with the last snapshot you trust. That's `before.tfstate`, or the latest `partial-<n>.tfstate` if you're already finishing a partial removal. The comparison sorts resources and check results, because Terraform can reorder both on every state pull.

```bash
last=before.tfstate   # or the latest partial-<n>.tfstate
terraform state pull > recovery.tfstate
jq '.lineage, .serial' "$last" recovery.tfstate
normalize='del(.serial) | .resources |= sort_by(.module // "", .mode, .type, .name) | .check_results |= (if . == null then . else map(if .objects == null then . else .objects |= sort_by(.object_addr) end) | sort_by(.object_kind, .config_addr) end)'
diff <(jq -S "$normalize" "$last") <(jq -S "$normalize" recovery.tfstate)
```

The snapshots and the diff can contain secrets, so handle them like the state itself. Have a reviewer read every difference. `terraform state rm` changes only the state, never the live policies.

- **Same lineage and serial, and no differences.** The removal didn't write state. Start this step over from the dry run.
- **Same lineage, serial exactly one higher, and every difference is a removed instance of an address in `removals`.** If every address in `removals` is now gone, use this snapshot as the post-removal state: copy `recovery.tfstate` to `after.tfstate`, make a fresh handoff plan, run the check from the step above with every snapshot as described below, and only continue if it passes. If some are still in state, finish the removal as described below.
- **Anything else,** such as a different lineage, a serial more than one higher, or any other difference. Something else wrote the state. Reconcile each change with a reviewer before going on.

To finish a partial removal, keep every partial snapshot under its own name, in order, and remove the addresses that are still in state. Keep the original `before.tfstate` and the report. The first partial snapshot is `partial-1.tfstate`. If the next attempt is partial too, its snapshot becomes `partial-2.tfstate`, and so on.

```bash
latest=partial-1.tfstate   # partial-2.tfstate for a second partial attempt, and so on
mv recovery.tfstate "$latest"
jq -r '.removals[].address' handoff-report.json \
  | grep -Fx -f <(jq -r '.resources[] | select(.mode == "managed" and (.instances | length) > 0) | ((.module // "") | if . == "" then "" else . + "." end) + .type + "." + .name + "[0]"' "$latest") \
  > remaining.txt
xargs terraform state rm -dry-run < remaining.txt
```

The dry run must print `Would remove` once for every line in `remaining.txt`, and nothing else. Check the lineage and serial again, then run it without `-dry-run`, pull the result and make a fresh handoff plan.

```bash
xargs terraform state rm < remaining.txt
terraform state pull > after.tfstate
terraform plan -out=handoff.tfplan
terraform show -json handoff.tfplan > handoff.json
```

If that removal is partial as well, go back to the comparison above with the latest partial snapshot as `last`. Otherwise, run the check from the step above with every snapshot, in the order they were taken. Pass `--after partial-1.tfstate --after after.tfstate` (with each `partial-<n>.tfstate` in between) instead of the single `--after`. The helper checks each removal against the original inventory. Each one has to remove at least one reviewed binding that's still in state, change nothing else and bump the serial by exactly one, and together they have to remove every binding in `removals`. Only continue if it passes.

From here on, the handoff check and the retirement check in step 5 take the same `--after` list in the same order. The `--retired-plan` check after retirement doesn't take `--after` at all. Keep all the snapshots. The last one, `after.tfstate`, is the post-removal state, and it's the file whose SHA-256 goes in the retirement evidence.

Don't compare with `terraform state list -state=…`. With a remote backend Terraform ignores `-state` and reads the remote state for both sides. Don't push `before.tfstate` back with `terraform state push -force` either. A forced push skips Terraform's lineage and serial checks, so it can overwrite a change that another writer made, or reuse a serial.

If security's import fails, the live policies keep working, but Terraform may have imported some objects before the failure. Keep the writers paused, check which objects each state now holds, and plan the remaining imports again before you retry. Never put a binding back into the data-plane state for an object that security has already imported, because two states would then own it.

**To roll back** before the state removal, set `iam_migration_phase = "validate"` and apply, as in step 3. Don't use `handoff_rollback` yet, because with the bindings still in state its plan deletes the bucket policies and Lambda permissions.

Every rollback switches roles, so like the cutover it publishes a new MigrateDatabaseFunction version and runs the database migration invocation again, unless `invoke_database_migrations = false`. Both `validate` and `handoff_rollback` still look up the customer IAM, so they only plan while the customer roles exist and pass the checks in [What the module checks](#what-the-module-checks).

After the state removal, set `iam_migration_phase = "handoff_rollback"` and apply. Workloads return to the managed roles and the policies stay with security. Don't go back to `validate`, `cutover` or `null` after the removal. Those phases have the module write the bucket policies and Lambda permissions again, which overwrites security's bucket policies or fails on the existing statement IDs. To cut over again from `handoff_rollback`, set `handoff`, then verify the rollout and record the identities again as in step 3.

### 5. Retire managed IAM

Workload rollback ends before the IAM deletion. It ends as soon as anyone removes access that the managed roles need, such as the overlap grants from step 1, because `handoff_rollback` would then switch workloads to roles that no longer work. So decide that you're done with rollback first, then do the cleanup, then retire.

1. Confirm that rollback is no longer needed.
   - The cutover rollout is verified, the old ECS tasks and Brainstore instances are gone, and in-flight work has finished.
   - Scheduler retries an undelivered event for up to 24 hours, so deliveries under the managed roles can arrive that long after the cutover. Wait until that window has passed, then confirm that no invocation started under a managed role is still running.
   - With quarantine on, nothing uses a quarantine function or published version that runs as the managed `<deployment_name>-QuarantineFunctionRole`, and no calls to one are in flight. Check the role of each function and published version in the quarantine VPC. If quarantine functions still use the managed role after the cutover, stop and contact Braintrust before you retire.
   - Security has imported every policy and both plans are clean.
1. Clean up anything that names a managed role, such as the overlap grants from step 1. Once a role is deleted, AWS shows it in a policy as its unique ID instead of its ARN. Let the change propagate, then check that the customer roles still have the access they need.

   If the cleanup changed the KMS key policy or an S3 endpoint policy, the next data-plane refresh shows drift on the key or endpoint, and the retirement check rejects it as drift on a protected resource. Record the new documents in the data-plane state with a reviewed refresh. Keep the configuration at `handoff` and the writers paused.

   ```bash
   terraform plan -refresh-only -out=refresh.tfplan
   terraform show -json refresh.tfplan | jq '.resource_drift'
   ```

   Review the drift before you apply anything. On the KMS key, the S3 endpoints and the other protected resources, it must show only the policy changes from the cleanup. Drift on unprotected resources, such as the database's latest restorable time, is fine. If a protected resource shows anything else, stop and reconcile it, and don't refresh again to make it go away. Once the drift checks out, apply exactly that plan and save the result.

   ```bash
   terraform apply refresh.tfplan
   terraform state pull > current.tfstate
   ```

   Make the retirement plan below from this state, and pass `--retirement-state current.tfstate` with a `reconciliation` record.

Then change the data-plane configuration.

```hcl
create_iam          = false
iam_migration_phase = "retired"

override_iam_names = {
  # The same map as security's call
}

# Remove permissions_boundary_arn, the two trust overrides, the two additional
# policy lists, s3_export_assume_role_arns, ai_gateway_bedrock_assume_role_arns
# and ai_gateway_bedrock_inference_profiles. Security's call keeps them.
```

Save the plan and its JSON.

```bash
terraform plan -out=retire.tfplan
terraform show -json retire.tfplan > retire.json
```

The plan deletes every role, policy, attachment and instance profile under `module.iam`, including `<deployment_name>-DefaultRole`, which security doesn't create. It also creates `terraform_data.external_iam_requirements[0]` with the value `retired`. Everything else is unchanged, because workloads already use the customer roles.

The retirement check binds that plan to evidence from your deployment workflow. The workflow writes the evidence after it has verified everything above and saved `retire.json`, because the evidence includes that file's SHA-256. Someone approves the evidence file's SHA-256 separately. The helper can't check live AWS facts itself. It checks that the evidence, the plan and the state agree. If the state removal in step 4 took more than one command, replace `--after after.tfstate` below with the same `--after` list, in the same order, that passed in step 4.

```bash
./check-iam-migration-state \
  --before before.tfstate \
  --after after.tfstate \
  --handoff-plan handoff.json \
  --retirement-plan retire.json \
  --retirement-evidence evidence.json \
  --retirement-evidence-sha256 "<approved SHA-256 of evidence.json>" \
  --module-prefix module.braintrust-data-plane \
  --working-directory . \
  --backend-type s3 \
  --backend-config-sha256 "$backend_digest" \
  --workspace default
```

If anything has applied since the state removal, such as a normal deployment during the handoff, add `--retirement-state current.tfstate` from a fresh `terraform state pull`. The evidence then also needs a `reconciliation` record. The helper accepts that state only on the same lineage at a later serial, with the managed IAM unchanged and none of the removed bindings back in state.

The evidence is one JSON object. Its keys are listed below. The script's docstring has an example that covers everything except `cutover_iam`, `current_iam` and `cleanup_receipt`, which it describes in prose.

| Key | Contents |
| --- | --- |
| `workflow_id` | Your pipeline's run ID. |
| `context` | `backend_type`, `backend_config_sha256`, `workspace`, `module_prefix`, `account_id`, `region` and `deployment_name`. |
| `source` | The `lineage` and `serial` of the state that the plan was made from, `after.tfstate` or `--retirement-state`. |
| `plan_sha256` | The SHA-256 of `retire.json`. |
| `handoff_plan_sha256`, `after_sha256` | The SHA-256 of `handoff.json` and of `after.tfstate`. |
| `cutover_succeeded`, `runtime_verified`, `policies_adopted`, `cleanup_verified` | `true`, once your workflow has verified each one. |
| `cutover_iam`, `current_iam` | The readback you recorded in step 3, and a second one from just before retirement. Each has `identities`, keyed by `role.<key>` and `instance_profile.brainstore`, with the `arn` and `unique_id` (the `RoleId` or `InstanceProfileId`, and `role_id` for the profile's role). Each also has a `permissions_sha256` that covers trust, boundaries, policy documents and versions, attachments, grants, the deployer's permissions and the IAM configuration revision. |
| `cleanup_receipt` | Only when permissions changed after the cutover, for example to remove overlap grants. It holds the same `context` as above, the `identities` from `cutover_iam`, the approved `before_sha256` and `after_sha256` (the two `permissions_sha256` values), `approved = true`, and `runtime_verified = true` from a check after the change. |
| `reconciliation` | Only with `--retirement-state`. It holds `reviewed = true` and `removal` and `current` records, each with the `lineage`, `serial` and `sha256` of that snapshot. |

The customer identities can't change between the cutover and retirement. A role that was recreated has a new unique ID and fails the check. Expect `"retirement_plan_passed": true`. The helper also exits 0 without that key when the retirement flags are missing, for example if you rerun the step 4 command, so check for the key, not only the exit code. When the check passes, apply exactly `retire.tfplan`.

If that apply fails after deleting some of the managed IAM, stop. Don't retry, and don't roll workloads back. The helper won't admit a second retirement plan once the managed IAM has changed, so reconcile what was deleted and prepare a separately reviewed recovery plan.

### After retirement

Keep `create_iam = false` and `iam_migration_phase = "retired"` permanently. The stack then follows the rest of this guide like any external stack, except that it keeps its module-managed VPCs.

Terraform alone can't stop a return to managed IAM. If someone restores an ordinary managed configuration, removing both settings and the name maps, the ownership marker still holds the original `true`, and the plan recreates managed IAM and the policy writers. So your deployment pipeline has two jobs from here on.

1. Enforce the minimum module version that you migrated with, and the `retired` phase.
1. Check every plan before applying it.

   ```bash
   ./check-iam-migration-state --retired-plan plan.json --module-prefix module.braintrust-data-plane
   ```

   It fails when a plan drops the ownership markers, contains any managed IAM resource, bucket policy, Lambda permission, `aws_kms_key_policy` or `aws_vpc_endpoint_policy` under the module (even an unchanged one), or deletes, replaces, moves or changes the policy on the KMS key or the S3 endpoints. Ordinary changes elsewhere pass. A [teardown](#teardown) fails this check too, so give it its own reviewed path through the pipeline.

## What stops you from converting a stack

Setting `create_iam = false` on a stack that created its own IAM would destroy every role its workloads use. The supported way to move a stack is the [migration](#migrate-an-existing-stack), which only switches `create_iam` at retirement. Everything in this section is about stopping a direct flip.

The module catches honest mistakes at plan time where the check is cheap. It documents deliberate bypasses and doesn't defend against them. Two checks work together.

1. **The ownership tag.** `modules/iam` tags every role, managed policy and instance profile it creates with `BraintrustIAMOwner`. A stack that created its own IAM uses `braintrust`, and customer-managed roles use `customer`. With `create_iam = false` the plan fails unless every role the module looks up, and the role in the Brainstore instance profile, carries `customer`. A `braintrust` tag fails with a message that a module-managed stack owns the role. A missing tag fails too, which catches a stack that skipped v7.3.0.
2. **The ownership marker.** `terraform_data.iam_ownership_mode` stores the `create_iam` value that the stack first applied with and checks it on every later plan. Changing `create_iam` in either direction fails at plan time with `Resource postcondition failed` and the message `Keep the original create_iam setting unless finalizing a verified managed IAM migration`. It fails regardless of name overrides, `existing_iam` references or legacy role names. The one exception is [retirement](#5-retire-managed-iam): a managed stack can switch to `false` with `iam_migration_phase = "retired"`, and only if it recorded a cutover in `terraform_data.iam_cutover`. Without that record, the plan fails with `Retirement requires a prior cutover`. The marker doesn't run on destroy plans, so a plain `terraform destroy` works on every stack. The marker is created only after every role and instance profile that this stack creates or looks up exists, so a failed IAM apply leaves no marker. On a managed stack that wait is wider than the roles: the Brainstore waiter's policy reads the Brainstore Auto Scaling group names and the waiter's log group, and the other policies read the KMS key, buckets and secrets, so the marker also waits for the database, the Brainstore groups, the waiter log group and the KMS key. A first apply that fails earlier leaves no marker. That keeps a stack that forgot `create_iam = false` able to plan again with the right value (see [If you forgot `create_iam = false`](#if-you-forgot-create_iam--false)).

On a stack that has applied v8, any plan that changes `create_iam` outside retirement fails. On a stack that hasn't, typically a v7 stack on its first v8 apply, the tag check is the only guard. These are out of reach, and each leads to the same result on a stack without the marker: a `create_iam = false` plan that destroys every managed role, policy and instance profile.

- A manual state edit, including removing the marker.
- `-replace` or `taint` on the marker, which resets the stored value.
- Removing the whole configuration.
- A `-target` run that excludes the marker, and a stale saved plan.
- Tagging a module-managed role `customer`, or removing or changing its `braintrust` tag, on a stack without the marker.
- On a stack without the marker, name overrides, `existing_iam` references or legacy role names that point the lookups at roles you tagged `customer`, while the module-managed roles are still in state.

The result is a production outage, because ECS tasks, Brainstore and the Lambda functions lose their credentials, and it lasts until the IAM is rebuilt. Don't retag module-managed roles, and don't try to convert a stack with any of the above. Use the [migration](#migrate-an-existing-stack) instead.

## What the module checks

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

## Names

Every role and the Brainstore instance profile has a default name from `deployment_name`. The [role keys](#role-keys) table below lists them. Both maps default to `{}`, and both are rejected when `create_iam` is `true`, unless `iam_migration_phase` is set.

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

The standalone call also accepts `policy.api_handler` and `policy.api_handler_quarantine`, which rename the two managed policies that it otherwise names from `deployment_name`. They accept only `name`, and only a call with `iam_owner = "customer"` accepts them. This stack doesn't look policies up, so it accepts the same map and ignores those two keys. A new stack doesn't need them. A [migration](#1-create-the-customer-iam) does, because the managed copies already hold the default names.

The standalone IAM module preserves existing names for `api_handler`, `brainstore` and `db_monitoring`. If changing `deployment_name` or adding, changing or removing a name override would rename one of these roles, the plan fails and reports its current name. Use names known at plan time so you see this check before applying.

For an intentional rename, schedule a maintenance window. Explicitly replace the affected `aws_iam_role` in the standalone IAM configuration with `terraform apply -replace=<resource-address>`, then immediately apply the data-plane configuration with the matching name. Workloads can lose access between applies because they still reference the old ARN. Renaming other roles also replaces them.

## Role keys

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

## What external mode rejects

The plan fails, with a message that names the input, for each of these:

- External EKS, Loop and MicroVM, remote support and the bastion, module-managed Flow Logs, and Brainstore on ECS (`enable_brainstore_burst_readers`, `enable_brainstore_ecs_readers`, `enable_brainstore_ecs_fast_readers` and `enable_brainstore_dedicated_compute`).
- On a new stack, a module-managed main VPC or quarantine VPC. A [migrated](#migrate-an-existing-stack) stack keeps the networks it already has. Otherwise supply `existing_vpc_id`, the existing subnets and, with quarantine, `existing_quarantine_vpc_id` and its three subnets.
- Quarantine PrivateLink, in public mode through `use_private_gateway_quarantine_proxy` and in private mode through `create_quarantine_api_access`.
- Inputs that put IAM content on the infrastructure side: `override_api_iam_role_trust_policy`, `override_brainstore_iam_role_trust_policy`, `permissions_boundary_arn`, `service_additional_policy_arns` and `brainstore_additional_policy_arns`. Set these inputs in the standalone IAM configuration.
- Nonempty `s3_export_assume_role_arns`, `ai_gateway_bedrock_assume_role_arns` or `ai_gateway_bedrock_inference_profiles`. They only set permission scopes, which this module doesn't write in external mode. Pass these inputs to the standalone IAM module.
- `enable_eks_pod_identity = true`, `enable_eks_irsa = true`, and a non-null `existing_eks_cluster_arn` or `eks_namespace`. They only shape the role trust that this module doesn't render in external mode, so they would be silently ignored.

## Region and input-hash tags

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
- `braintrust_api_extra_secrets`, `ai_gateway_extra_secrets` and `brainstore_extra_secrets` stay separate lists, because they grant different roles. A secret moved from one to another changes the hash. `loop_runtime_extra_secrets` isn't hashed, because the Loop execution role belongs to the Loop module.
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

## Standalone IAM configuration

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

  # Set these when this stack sets postgres_connection_override or create_database = false.
  # The credentials ARN is the override secret, or the existing database secret.
  # database_credentials_kms_key_arn is existing_postgres_connection.credentials_kms_key_arn.
  # An override secret's key is kms_key_arn, not this one.
  # use_postgres_connection_override                    = true
  # postgres_connection_override_credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-AbCdEf"
  # database_credentials_kms_key_arn                    = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"

  # Set these to the same values as this stack's inputs of the same name.
  # braintrust_api_extra_secrets          = []
  # ai_gateway_extra_secrets              = []
  # brainstore_extra_secrets              = []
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
| `braintrust_api_extra_secrets`, `ai_gateway_extra_secrets`, `brainstore_extra_secrets`, `function_secret_keys`, `service_token_secret_keys`, `ai_gateway_usage_signing_key` | The same inputs on this module. The execution roles read these secrets, the Brainstore role reads `brainstore_extra_secrets` and the keyrings when Brainstore runs on EC2, and the gateway task role signs with this key. Leaving `brainstore_extra_secrets` empty doesn't change an existing hash. | The inputs hash |
| `enable_brainstore_ec2_ssm`, `brainstore_enable_export`, `api_ecs_enable_execute_command`, `ai_gateway_enable_execute_command`, `diagnostics_transcript_log_group_name` | The same inputs on this module. | The inputs hash |
| `kms_key_arn`, `existing_quarantine_vpc_id` | The same inputs on this module. | The inputs hash |
| `custom_ca_bundle_secret_arn` and `custom_ca_bundle_kms_key_arn`, `existing_brainstore_license_key_secret`, `existing_brainstore_s3_bucket_arn` and `existing_brainstore_s3_bucket_kms_key_arn` | The same inputs on this module. | The inputs hash |
| `existing_attachment_s3_bucket_arn` and its key, `external_attachment_s3_bucket_arns` and `external_attachment_s3_bucket_kms_key_arns` | The same inputs on this module. | The inputs hash |
| `use_postgres_connection_override`, `postgres_connection_override_credentials_secret_arn`, `database_credentials_kms_key_arn` | Whether the Postgres URL secret is the assembled secret (`postgres_connection_override` or an existing database), the caller's credentials secret ARN, and the KMS key on an existing-database secret. Unset values stay out of the hash. | The inputs hash |
| Module version | Pin both `source` lines to the same tag. | Nothing |

Use the same module version on both sides. Pin both `source` lines to the same tag. A hash only compares inputs, so two versions that render different policies from the same inputs pass.

When a shared input changes, apply the IAM configuration first, so this stack's lookups find the updated roles. The inputs hash enforces that order: this stack's plan fails until the IAM apply has retagged the roles with the new hash. [Changing a shared input](#changing-a-shared-input-on-an-external-stack) covers what that means for a removal.

### Permissions for the IAM deployment role

The principal that applies the standalone call tags what it creates, and the tag values change on every hashed-input change, so it needs these on every apply and not only the first:

- `iam:TagRole`, `iam:TagPolicy` and `iam:TagInstanceProfile`, for the keys `BraintrustIAMOwner`, `BraintrustIAMDeploymentRegion` and `BraintrustIAMConfigHash`.
- The matching `iam:ListRoleTags`, `iam:ListPolicyTags` and `iam:ListInstanceProfileTags`.
- `iam:UntagRole`, `iam:UntagPolicy` and `iam:UntagInstanceProfile`, but only when a key goes away. That happens when `iam_owner` leaves `customer`, on a downgrade, or when you remove a `custom_tags` key.

Service control policies, organization tag policies and permissions boundaries must allow both new keys, as they must allow `BraintrustIAMOwner`. A `TagRole` that fails leaves the old hash on a role while its policies are already updated. See [If the plan fails on the region or inputs hash](#if-the-plan-fails-on-the-region-or-inputs-hash).

## Before you apply

Before the first data-plane apply, verify the IAM resources and account permissions below. Apply the bucket policies once the buckets exist.

- The roles and the Brainstore instance profile from the standalone call. The principal that applies it needs the tag permissions in [Permissions for the IAM deployment role](#permissions-for-the-iam-deployment-role).
- AWS services own their service-linked roles. Check that the roles for ECS, Application Auto Scaling, RDS, ElastiCache, Elastic Load Balancing and Auto Scaling already exist. Public deployments also need the CloudFront VPC origins role (`AWSServiceRoleForCloudFrontVPCOrigin`). Leave existing roles in place. If a required role is missing, have an authorized account administrator initialize it for the service before deployment. The supplied `scripts/create-service-linked-roles.sh` helper covers only Auto Scaling.
- For the principal that applies this stack: `iam:GetRole` and `iam:GetInstanceProfile` on the roles and the profile, which the lookups need even though nothing is created, `iam:GetRole` on `AWSServiceRoleForAutoScaling`, which the KMS module reads for its key policy, and `iam:PassRole` scoped to each role with the right `iam:PassedToService`.
- For the principal that applies this stack, the EventBridge rule permissions in the [Scheduler preflight](../MIGRATION_V8.md#before-you-apply). The stack creates the disabled rules and their targets in v8.0, even though it writes no Lambda permission. The release after v8.0 deletes them.
- The TLS-only policies on the three module-created buckets, applied after this stack creates them.

## Who owns what

You own the roles, their policies and the instance profile, and also the TLS-only policies on the three module-created buckets. This module no longer writes them when `create_iam = false`, and it doesn't check that they exist. Applying, enforcing and repairing them is your responsibility. The data-plane module still manages its buckets, log groups, functions and compute. If the module created the KMS key, it continues to manage the key and its policy. On a [migrated](#migrate-an-existing-stack) stack it manages the key but not its policy, and it doesn't write the S3 endpoint policies either, because security took those over in the handoff. Changes to `additional_kms_key_policies`, tags or the module version can update the key, and on a new external stack its policy too. Keep the deployment role’s KMS permissions. On a migrated stack, that means the permissions to manage the key, not to change its policy, which security owns. The [optional KMS freeze guard](../MIGRATION_V8.md#optional-kms-freeze-guard) defaults to `false` and has limits.

Customer-managed policies scope the module's buckets, secrets, KMS key and Brainstore fleets by name prefix, the KMS alias `alias/braintrust/<deployment_name>` and tags, so it can create them before this module creates the resources. A bucket pattern such as `<deployment_name>-brainstore-*` also matches the buckets of a deployment whose name starts with `<deployment_name>-brainstore`. The module can't see other deployments, so pick deployment names that aren't prefixes of each other in one account, or use separate accounts. The Brainstore deployment waiter's policy is broader in the standalone call too: it covers every `<deployment_name>-brainstore*` Auto Scaling group, including the writer groups, where the managed call names only the reader and fast-reader groups.

Restrict who can create resources in two namespaces in your account: `alias/braintrust/*` KMS aliases, because a role scoped to `alias/braintrust/<deployment_name>` reaches whatever key carries that alias, and the `<deployment_name>-*` bucket names, because a bucket pattern reaches any bucket in the account that matches it.

## The first minutes of a new stack

Alias-based KMS authorization can take a few minutes to apply after the alias exists. On a new external stack you can see `AccessDenied` on KMS or Secrets Manager from the first API deployment, the database migration, the quarantine warmup or Brainstore. Apply again. If the second plan shows no changes, a service that already failed won't retry by itself. Force a new ECS deployment for the API and gateway services, or start an instance refresh on the Brainstore Auto Scaling groups.

## If the plan fails on the region or inputs hash

A `create_iam = false` plan that fails on `BraintrustIAMDeploymentRegion` or `BraintrustIAMConfigHash` means the standalone IAM configuration and this stack disagree ([Region and input-hash tags](#region-and-input-hash-tags)). The message lists the roles that don't match and prints the expected value. For the hash it also prints this stack's input values.

1. Compare the printed values with the `policy_inputs` output of the standalone IAM configuration. For a region failure, compare the `region` that each side passes.
1. If the printed values match the `policy_inputs` output of the standalone IAM configuration and the hash still differs, check that the IAM apply updated the role tags. A failed `iam:TagRole`, from a missing permission, a service control policy or a tag policy, leaves the old hash on a role while its policies are already updated. Fix the permission and reapply the IAM configuration.
1. Decide which side is wrong. If this stack changed an input on purpose, apply the same change to the IAM configuration first. If not, restore this stack's input.
1. Plan again after the IAM apply has finished. A role that has neither tag, which comes from a pre-release v8 head or from other tooling, needs the standalone call applied again at this module version. That adds both tags in place.

## Changing a shared input on an external stack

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

## Upgrading an external stack

Both sides use the same module version. Upgrade the standalone IAM configuration first and apply it, then upgrade this stack and apply it, back to back. If the release notes say the hashed inputs or the canonicalization changed, this stack's plans fail on the hash during the gap between those two applies. That's expected, and it ends when this stack applies at the new version. A plan on the old version fails the same way after the IAM configuration has been upgraded.

## If you forgot `create_iam = false`

With `create_iam = true` on a new external stack, what happens depends on the names:

- If you used the default names, the role creates fail with `EntityAlreadyExists`. A different path doesn't avoid that, because IAM role names are unique across the account whatever their path.
- If this stack's call sets `override_iam_names` or `existing_iam`, its validation fails the plan before any role create, because both need `create_iam = false`.
- If you used other names and this stack's call sets neither, the creates succeed. The stack builds a second set of `braintrust`-tagged IAM with the default names next to the first, and the marker stores `true`.

So check a new external stack's first plan for `aws_iam_role` creates before you apply it. The recovery below depends on which of these happened.

If the apply failed on `EntityAlreadyExists`, the marker isn't there, because it waits for IAM. Set `create_iam = false` and plan again. That plan destroys whatever the failed apply created that external mode doesn't own. Typically that's `spiderman-DefaultRole` with its policy and attachment, since the standalone IAM module doesn't create that role. It also includes the three TLS-only bucket policies (Brainstore, code bundle and Lambda responses), if the failed apply created them, because `manage_s3_bucket_policies` follows `create_iam`. Review that destroy list before you apply. Wait for this apply to finish before writing bucket policies on those buckets. `DeleteBucketPolicy` removes the whole policy, so it would delete your policy statements too.

If the apply fully succeeded, the stack has a duplicate set of IAM and the marker holds `true`. A new stack has no data yet, so run `terraform destroy` on it and create it again with `create_iam = false`. If it partly succeeded, destroy the roles it created while `create_iam` is still `true`, before you flip it.

## If the marker holds the wrong value

This should only happen on a stack that applied a pre-release head without the marker's wait for IAM, or after a state edit. Recover only when `terraform state list` shows no `module.iam.aws_iam_role` other than `default`, so the stack really owns no IAM:

1. Set `create_iam` to the intended value.
1. Run `terraform plan -replace=terraform_data.iam_ownership_mode -out=marker.tfplan`. The postcondition runs at apply against the new value, so the plan doesn't fail on it.
1. Confirm the plan replaces only the marker. When you switch to external mode, the `default` role and bucket policy destroys described in the previous entry are also expected.
1. Run `terraform apply marker.tfplan`.

`-replace` on the marker is otherwise one of the [bypasses](#what-stops-you-from-converting-a-stack), and it leads to the outage described there. Never use it on a stack whose state holds module-managed roles.

## Teardown

A plain `terraform destroy` works on every stack, because the marker's check doesn't run on destroy plans. On a migrated stack, the `--retired-plan` check in your pipeline rejects a destroy plan, so run the teardown through a separately reviewed exception, and coordinate with security, whose state holds the policies on the buckets, the KMS key and the S3 endpoints.

If `enable_kms_key_freeze` is on, a destroy that stops after it deleted the KMS alias fails on the next try, because the guard's lookup can't read `alias/braintrust/<deployment_name>`. Set `enable_kms_key_freeze = false` and destroy again, or turn the guard off in an apply before you destroy. A key that's already scheduled for deletion doesn't block a destroy. Its alias still exists, so the lookup reads it, and the lookup's `PendingDeletion` postcondition doesn't run on a destroy plan. See [Optional KMS freeze guard](../MIGRATION_V8.md#optional-kms-freeze-guard).

On an external stack, destroy this stack before deleting its roles. The lookups run on destroy plans too, and a lookup that can't find its role fails the destroy plan, so deleting the roles first blocks the destroy. The lookups' postconditions don't run on a destroy plan, so a tag mismatch alone doesn't block it. If the roles have already been deleted, reapply the standalone IAM configuration to create them again, and then you destroy.

## Downgrading

A downgrade to a release before the marker, after the apply, removes the marker's protection. The tag check still fails an external-mode plan before it can destroy module-owned IAM, because a missing tag fails the check. Module-managed stacks keep the unsupported [rollback](../MIGRATION_V8.md#rollback) rules.

A migrated stack can't go back to a release from before migration support. That release doesn't accept `iam_migration_phase`, and with an ordinary managed configuration it would plan to recreate managed IAM and the policy writers. Keep the minimum module version from [After retirement](#after-retirement) enforced.

## References

- [Migrating to v8](../MIGRATION_V8.md) - Finish this before you start either path here.
- [External IAM example](../examples/braintrust-data-plane-external-iam) - A new stack in external mode, with the standalone call alongside it.
- [`scripts/check-iam-migration-state`](../scripts/check-iam-migration-state) - The offline state and plan checks for the migration. Its docstring has the full evidence format.
- [Terraform `state rm`](https://developer.hashicorp.com/terraform/cli/commands/state/rm)
- [Terraform `import` blocks](https://developer.hashicorp.com/terraform/language/import)
