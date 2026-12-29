# Braintrust Terraform Module

For the latest guidance, always refer to the official Braintrust documentation:

- [Self-hosting overview](https://docs.braintrust.dev/admin/self-hosting)
- [Protected Diagnostics transcripts](docs/diagnostics-transcripts.md)
- [Customer-managed IAM](docs/customer-managed-iam.md)
- [Upgrade your deployment](https://docs.braintrust.dev/admin/self-hosting/upgrade/routine)
- [Data Plane 2.0 upgrade guide](https://docs.braintrust.dev/admin/self-hosting/upgrade/v2)

For Braintrust-managed deployments, review the
[AWS BYOC access model](managed-byoc/README.md).

This module is used to create the VPC, databases, API and gateway ECS services, Brainstore, and associated resources for the self-hosted Braintrust data plane.

## Major versions

Always upgrade **one major version at a time**. For example, go from v4 → v5 → v6. Do not jump from v4 directly to v6.

Each major version may include required configuration changes or a multi-step apply sequence. Follow the migration guide for the version you are upgrading to before applying, and review the [routine upgrade guide](https://docs.braintrust.dev/admin/self-hosting/upgrade/routine) for the general process of updating the module version and applying changes.

- [Migrating from v5 to v6](MIGRATION_V6.md)
- [Migrating from v6 to v7](MIGRATION_V7.md)
- [Migrating from v7 to v8](MIGRATION_V8.md)
- [Migrating from v8 to v9](MIGRATION_V9.md)

### Brainstore and API upgrades

A normal `terraform apply` waits for the reader and, when enabled, fast-reader Brainstore fleets before updating the API ECS services and the API, catchup ETL, automation, and billing Lambda functions. Their launch-template updates keep the existing ASGs and use a deployment Lambda to start and wait for instance refreshes. The writer and AutomationWriter pools use their own asynchronous ASG instance refreshes and do not block API updates.

For the gated reader fleets, the helper checks the exact numbered launch-template version, ASG and target health, and termination of old instances. Healthy instances from the previous version do not satisfy it. Refreshes can temporarily double capacity to preserve availability. API deployments remain blocked if a gated refresh fails, health checks fail, or the final attempt reaches its 14-minute waiting budget. Terraform automatically invokes the controller a second time during the same apply after the first waiting budget expires, resuming the active refresh with another 14-minute budget. The final invocation also rechecks readiness when the first attempt completes. Fix any reported failure and rerun `terraform apply`; the gate rechecks AWS state and resumes an active refresh. Each retry gets a fresh waiting budget and inspects live AWS state.

The module installs the deployment Lambda from a regional Braintrust artifact using the ECS API release tag. `braintrust_api_version_override` is respected. Customers need only Terraform and its providers; no local scripts, build tools, CloudFormation stack, or additional service credentials are required. The Terraform identity needs `lambda:InvokeFunction` on the deployment function, in addition to its existing resource-management permissions. Lambda logs include fleet progress and refresh IDs under `/braintrust/<deployment>/<deployment>-BrainstoreDeployment`.

This ordering applies only to the module-managed reader and fast-reader Brainstore EC2 fleets. External EKS deployments retain their own rollout process. Bootstrap resources, including database migrations, remain available before Brainstore starts. Existing API versions must remain compatible with the new Brainstore version during the rollout. Manual ASG replacements sharing an existing target group are rejected while old targets remain; they are outside the in-place launch-template rollout path.

## How to use this module

To use this module, **copy the [`examples/braintrust-data-plane`](examples/braintrust-data-plane) directory to a new Terraform directory in your own repository**. Follow the instructions in the [`README.md`](examples/braintrust-data-plane/README.md) file in that directory to configure the module for your environment.

The default configuration is a large production-sized deployment. Please consider that when testing and adjust the configuration to use smaller sized resources.

Before the first deployment in a new AWS account, run `./scripts/create-service-linked-roles.sh` with credentials for that account. When creating a KMS key, the module reads `AWSServiceRoleForAutoScaling` during planning and fails if it is missing; the Terraform identity needs `iam:GetRole` for that role. The role remains account-owned and is not created or deleted by this module. Supplying an existing `kms_key_arn` skips this module-managed KMS check; the key owner remains responsible for its Auto Scaling permissions.

## Database migrations

Apply invokes `MigrateDatabaseFunction` when that function's version changes. The API services wait for that invocation. Set `invoke_database_migrations = false` to keep the function deployed and not call it. Turning the flag back on invokes the function on the next apply.

A `moved` block keeps an existing invocation at its new address, so this upgrade does not call the function again. Downgrading after the apply creates the invocation again and does call it.

## Who creates the IAM roles?

By default the module creates every IAM role, policy and instance profile through `modules/iam`. If your security team creates IAM separately, set `create_iam = false` on a **new** stack, or move an existing stack over with the [migration](docs/customer-managed-iam.md#migrate-an-existing-stack). The module then looks the roles up by name, or by an ARN in `existing_iam`, and creates no IAM, no S3 bucket policy and no Lambda permission. Your security team runs `modules/iam` on its own with `iam_owner = "customer"`, in the same account and region, to create them.

```hcl
create_iam = false
```

The plan fails unless every role it looks up carries `BraintrustIAMOwner = customer`. Those roles must also carry the region and a hash of the policy-shaping inputs that your security team's `modules/iam` call set, and both have to match this stack, so the two calls can't drift apart without a plan failure. `terraform_data.iam_ownership_mode` then fails any later plan that changes `create_iam`, because a flip would plan to destroy every role. The migration switches it only at its last step. External mode rejects several features and inputs, which the [customer-managed IAM guide](docs/customer-managed-iam.md#what-external-mode-rejects) lists in full.

The [external IAM example](examples/braintrust-data-plane-external-iam) shows the configuration, and the [customer-managed IAM guide](docs/customer-managed-iam.md) covers the checks, names, security's standalone call, the migration, teardown and what goes wrong if you retag a module-managed role.

### What does the IAM permission manifest list?

Each GitHub Release has two files attached, `permission-manifest.json` and `permission-manifest-versions.json`. The manifest holds the policy documents that `modules/iam` and the other modules that write IAM generate, in a fixed set of coverage profiles rather than every feature combination, so your security team can review them and diff one release against the next. The versions file records which Terraform and provider versions generated it.

The documents use placeholders in place of deployment values. The manifest's `placeholders` list names every one it uses. Any other value in a document is a literal, and most literals are real resources the module hardcodes, so read them. Examples are the remote-support role's trust principals, `arn:aws:s3:::amazoncloudwatch-agent/*`, the `braintrust-assets-<region>` bucket, `AWSServiceRoleForAutoScaling` and the AWS managed policy ARNs. A few literals come from the Loop and remote-support test profiles, such as `key/test` or `secret:database`. Those are test inputs, not real resources. Every other test input becomes a `${input:<name>}` placeholder. The test profiles number their KMS keys `key/00000000-0000-0000-0000-00000000000N`, and generation fails if one is left in a document, so a test key can't pass for a real one.

The manifest doesn't cover everything that grants access to your account. It leaves out permission boundaries, the deployer's own permissions, the `managed-byoc` policies, policies you supply (trust overrides and `additional_kms_key_policies`), and Lambda resource policies such as the EventBridge `aws_lambda_permission` resources, three by default and four with `enable_quarantine_pruner`. Review those separately. It also leaves out the grants of inputs that only Braintrust staff set for internal use, since no customer deployment sets them.

| Placeholder | Meaning |
| --- | --- |
| `${input:<name>}` | A value your deployment supplies, such as `${input:account_id}` or `${input:kms_key_arn}`. |
| `${role:<key>}` | A role the module creates. |
| `${binding:<name>}` | A value AWS assigns at apply time that isn't a module input, such as a bucket or log group the module creates. |

One `${input:...}` placeholder isn't exactly what you set. `${input:brainstore_locks_s3_path}` is that path without its leading slash, so the default `/locks` shows up as `locks`.

**Note** - An `arn:aws:` in the manifest marks a hardcoded partition. The generator uses a mock partition, so every ARN the module builds from the real one shows `arn:${input:partition}:`, and the literal `arn:aws:` ones are the places that would need a change to support GovCloud or China.

The files aren't committed. Run `mise run manifest` to generate them in the repository root. It also runs all the manifest's checks: every statement has a valid Sid, every policy resource is covered by a profile, every input of those modules is set by a profile or exempted with a reason, nothing from the mock inputs is left in a document, and two runs give the same output.

## Brainstore license secret

The module uses one license secret for Brainstore EC2, API ECS, Gateway ECS, and Loop runtime.
A supplied `existing_brainstore_license_key_secret` object takes precedence over `brainstore_license_key`.
The caller owns that secret and its value.

```hcl
existing_brainstore_license_key_secret = {
  arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:brainstore-license-AbCdEf"
  kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
}
```

The secret must contain the license as a plain string and have one `AWSCURRENT` version.
The secret must use the deployment region.
`kms_key_arn` is optional when the secret uses the default Secrets Manager key.

This example assumes that the version resource uses the secret ARN as its `secret_id`:

```hcl
existing_brainstore_license_key_secret = {
  arn = aws_secretsmanager_secret_version.license.secret_id
}
```

Terraform reads version metadata with `secretsmanager:ListSecretVersionIds`. It does not read the existing license value.

Runtime roles receive access to the secret and the supplied KMS key.
For cross-account secrets, the caller controls the secret resource policy and KMS key policy.

Without a secret object, the module stores `brainstore_license_key` in a new secret under the deployment KMS key.
This path retains the supplied value in Terraform state.

ECS uses native secret injection. Brainstore fetches the value at startup.
With a caller-owned secret, this module keeps the value outside Terraform state.

A Terraform apply after a license rotation updates the pinned version in each consumer.
The version change triggers ECS deployments and Brainstore instance refreshes.
A secret rotation alone does not update tasks or instances before that apply.

External EKS creates no license secret because Helm owns license delivery.

## Existing Postgres database

**Use `create_database = false` only for a database this module has never managed.** Switching it off on a managed deployment plans to destroy the RDS instance, its credentials and URL secrets, and associated network resources. Passing the same endpoint and secret back through `existing_postgres_connection` does not transfer ownership. RDS deletion protection can block instance deletion while Terraform still removes secrets or ingress rules.

Set `create_database = false` on a new deployment to use an existing RDS instance. `postgres_connection_override` does not do this: it only changes the host or credentials of the instance the module still creates, which is how a deployment points services at RDS Proxy.

```hcl
create_database = false
existing_postgres_connection = {
  host                   = "database.example.internal"
  credentials_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-credentials-AbCdEf"
}
```

The secret must contain JSON `username` and `password` fields, and it must be in the same account and region as the deployment. Terraform reads it while planning, so the identity that runs Terraform needs `secretsmanager:GetSecretValue` on that secret. Set `credentials_kms_key_arn` when a customer-managed key encrypts it, and allow that same identity `kms:Decrypt` on the key. The secret policy and the key policy have to allow the identity too. The module reads that secret, stores a connection URL in a secret of its own, and grants Brainstore and the bastion `GetSecretValue` on the caller secret. It does not write a new version of the caller secret and does not change the instance, its password, its parameter group, or its security groups.

**Schema migrations still run by default.** If another deployment manages the shared schema, disable both the migration Lambda invocation and API startup migrations. Merge these settings into your module call and confirm the database already has the schema required by your API version.

```hcl
invoke_database_migrations = false
braintrust_api_extra_env_vars = {
  BRAINTRUST_SKIP_DB_MIGRATIONS = "true"
}
```

`postgres_instance_type`, the other `postgres_*` sizing inputs, `database_subnet_ids`, `existing_database_subnet_group_name`, and `database_authorized_security_groups` apply only when `create_database` is true.

The caller opens the port set by `existing_postgres_connection.port` (default 5432) on the existing instance for each security group this deployment actually uses:

- `api_security_group_id`, for the API tasks, the database migration function, and the other Lambda functions in the main VPC
- `brainstore_security_group_id`
- `loop_runtime_task_security_group_id`, when `enable_loop_runtime` is true
- `remote_support_security_group_id`, when `enable_braintrust_support_shell_access` is true

`lambda_security_group_id` is not attached to the migration function or any other current Lambda. Those functions use `api_security_group_id`. The group remains so a module-created database can keep its existing ingress rule.

The [CloudWatch module](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane-cloudwatch) still requires `monitoring_contract` version 2 and builds RDS alarms from the module-owned instance id and storage size. Leave its RDS alarms off when `create_database` is false. Those fields are null in that mode, and the CloudWatch module does not skip them.

Leave `create_database` at its default of `true` to retain a module-managed database. The module address stays `module.database`. Seven resources gain a `[0]` index through explicit `moved` blocks. Review the plan for address moves without database or secret replacement.

### Creating database ingress rules in the same apply

If Terraform creates the ingress rules and starts the data plane in one apply, the migration function and Brainstore can try to connect before the rules exist. Make the database host depend on the rules. For a deployment with Loop and support shell access disabled, add these resources alongside your `module "data_plane"` block:

```hcl
resource "aws_vpc_security_group_ingress_rule" "database" {
  for_each = {
    api        = module.data_plane.api_security_group_id
    brainstore = module.data_plane.brainstore_security_group_id
  }

  security_group_id            = var.database_security_group_id
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "terraform_data" "database_ready" {
  input      = var.database_host
  depends_on = [aws_vpc_security_group_ingress_rule.database]
}
```

Inside `existing_postgres_connection`, replace the literal host above with `host = terraform_data.database_ready.output`. Use the security group of the endpoint you connect to and match both rule ports to the database port. If you enable Loop or support shell access, include their security groups in `for_each`. This orders rule creation before startup. It does not test connectivity.

## Module Configuration

All module input variables and outputs are documented inline in the module's Terraform files (see `variables.tf`, `outputs.tf`, and the submodules for details).

### Private data plane

Private mode serves the data plane through an internal API ALB instead of CloudFront which is public.
See the [private data plane example](examples/braintrust-data-plane-private/) for requirements, configuration, and deployment steps.
We still recommend a public dataplane for ease of deployment however a private one is fully supported as long as all prerequisites are met. 

### Dedicated writer autoscaling

Dedicated EC2 writers have a fixed count by default. To use the count as a minimum, set a higher maximum and a backlog threshold (default 0.6 uncompacted segments per permit).

```hcl
brainstore_writer_instance_count      = 2
brainstore_writer_backlog_autoscaling = { max_capacity = 16, scale_out_threshold = 0.6 }
```

Two of three five-minute periods above the threshold add 25% capacity (at least one writer). Scale-in removes one writer at most every 15 minutes after projected load on the remaining writers stays below two thirds of the threshold for 15 minutes and desired capacity has not increased for two hours. Missing recent backlog or capacity data blocks scaling.

Changing reporting rolls hosts. Keep the current count as the floor until CloudWatch shows backlog and permit metrics. Hosts use loopback port 8135 for StatsD. ECS readers publish to `Braintrust/<deployment_name>/ECSReaders`. To disable scaling, restore the desired fixed count and remove `brainstore_writer_backlog_autoscaling` together.

### Automation writers

Set `brainstore_automation_writer_min_capacity` and `brainstore_automation_writer_max_capacity` to size the dedicated automation writer pool. Both must be positive integers. Enabled pools use a private NLB; otherwise, automation queries use the normal writer endpoint.

Set both capacity inputs or neither. When both are unset, the minimum uses `brainstore_automation_writer_instance_count` (default 0), and the maximum uses twice that count. A legacy count of 0 disables the pool when both capacity inputs are unset.

`brainstore_automation_writer_target_cpu_utilization` and `brainstore_automation_writer_target_memory_utilization` both default to 50%, with a 900-second warmup. Both targets can be overridden. Either policy can scale out; both must agree to scale in. Autoscaling owns desired capacity after creation.

Set `brainstore_automation_writer_queue_autoscaling = true` to scale on automation work instead of CPU and memory. Automation writers then publish queue and executor metrics to CloudWatch, and the CPU and memory targets are unused. The pool grows by 25% when more than 30,000 automation segments stay queued for 15 minutes, or when every node has less than 10% of query executor capacity free in 10 of 15 minutes. It shrinks by one instance at a time, at most every 15 minutes, when projected utilization with one fewer instance stays below 70% for 30 minutes. Enable it only with a Brainstore version that emits these metrics.

#### Upgrade impact

Existing enabled automation writer pools begin autoscaling on upgrade without configuration changes. For example, a legacy `brainstore_automation_writer_instance_count = 2` allows the pool to grow from 2 to 4 instances, potentially increasing EC2 costs. A legacy count of 0 remains disabled when both capacity inputs are unset.

To retain a fixed-size pool of 2 instances, set both bounds in your upgrade configuration:

```hcl
brainstore_automation_writer_min_capacity = 2
brainstore_automation_writer_max_capacity = 2
```

Upgrading an enabled pool also triggers a rolling instance refresh to publish ASG-level memory metrics. Equal bounds prevent autoscaling growth, but the existing rolling refresh preferences can still temporarily double capacity to preserve availability, incurring additional EC2 costs during the rollout.

### Scheduled jobs

Automation, billing, and catchup each have a schedule. `enable_scheduled_jobs` defaults to true. Set it to false to keep the functions deployed and leave those three schedules disabled. The quarantine pruner schedule is unchanged.

### Organization access configuration

Prefer ID-based organization access for new deployments:

```hcl
primary_org_name = "your-org-name"
allowed_org_ids  = "00000000-0000-4000-8000-000000000001,00000000-0000-4000-8000-000000000002"
```

`allowed_org_ids` is a comma-separated list of Braintrust Org IDs, not org names. Do not include spaces. You can find an org ID by hovering over the org name in the Braintrust UI. If you keep `braintrust_org_name` set to a specific org name for compatibility, that org is allowed by name today; include its Braintrust Org ID in `allowed_org_ids` for forward compatibility. `braintrust_org_name` remains supported for compatibility, but Braintrust plans to move toward ID-based configuration.

### Elasticache for Redis resources

This module supports both `aws_elasticache_cluster` (legacy) and `aws_elasticache_replication_group` resource for deploying Elasticache for Redis with enhanced security features. The default deploys `aws_elasticache_cluster` to prevent accidental resource replacement on existing deployments. Stronger security defaults are available with `aws_elasticache_replication_group`.

> [!IMPORTANT]
> Module v6.1.0 introduced support for `aws_elasticache_replication_group`, but it did not enable encryption at rest and used the default KMS key for encryption. If you deployed v6.1.0 **and** enabled `aws_elasticache_replication_group`, the replication group will be destroyed and replaced with a new one.

Encryption in transit and at rest, as well as auth token support, are available by setting `use_redis_replication_group` to `true` in the module invocation. **This is safe for new deployments.** Setting `use_redis_replication_group` to `true` on an existing deployment will replace the `aws_elasticache_cluster` with an `aws_elasticache_replication_group`. This should be considered a downtime event.

#### Redis auth token management

When `use_redis_replication_group` is enabled, Terraform generates a random auth token, configures the replication group with `auth_token_update_strategy = SET`, and stores a fully-rendered `rediss://` URL (including the token) in Secrets Manager. Clients (API ECS, gateway, Loop, Brainstore, and the support bastion) load that URL from Secrets Manager. Lambdas that cannot use Secrets Manager still receive an inline authenticated URL.

**Token rotation is not supported yet.** Leave the generated token in place. The auth-token secret uses `ignore_changes` on `secret_string` (same anti-churn pattern as RDS password secrets), so Terraform will not push a new token on apply. Do not hand-edit the auth-token or Redis URL secrets and expect apply to rotate ElastiCache safely — that path can rewrite clients back to a stale token. Coordinated rotation (ElastiCache `ModifyReplicationGroup` + secret updates + client rollouts) will come in a later module change.

#### Upgrading to this release

Expect apply impact on **every** stack, not only replication-group users. Ship this as a **minor** module bump and put rollback notes in the GitHub release notes:

- New ECS task definitions for API, ingest, background, gateway, and Loop (pinned Redis URL secret version) → rolling service deployments
- Brainstore launch-template user-data change → autoscaling instance refresh
- Support bastion replacement when `enable_braintrust_support_shell_access` is enabled (`user_data_replace_on_change = true`)
- Existing replication-group stacks that predate at-rest encryption / customer-managed KMS: Redis **replace** (`at_rest_encryption_enabled` and `kms_key_id` are ForceNew). Plan for Redis downtime. A downgrade can replace Redis again.

### BTQL audit logging

BTQL `query.read` audit logging is disabled by default. Enable it for specific Braintrust Org IDs with either strict or best-effort mode. The two modes are mutually exclusive.

```hcl
# Strict mode
btql_audit_logs_strict_org_ids = ["00000000-0000-4000-8000-000000000001"]

# Or best-effort mode
btql_audit_logs_best_effort_org_ids = ["00000000-0000-4000-8000-000000000001"]
```

Strict mode writes audit rows before returning query results. Best-effort mode writes audit rows asynchronously and logs failures.

### S3 Block Public Access ownership

By default, the module manages all four Block Public Access settings on its
Brainstore, code bundle, Lambda response, and optional VPC flow-log buckets.

For a **new deployment** where your security controls prohibit these writes, set:

```hcl
manage_s3_public_access_block = false
```

This skips the bucket-level configuration resources; it does not set any
protection to `false`. [AWS enables Block Public Access on new buckets by default](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html).
The customer owns maintaining these protections, preferably through protected
account or organization controls. An SCP denying configuration changes does not
itself enable Block Public Access. Bucket policies, encryption, versioning, and
other module-managed settings remain unchanged. Caller-provided buckets remain
outside this module's ownership.

Leave the default enabled for existing deployments. Changing it from `true` to
`false` plans deletion of the existing bucket-level configurations and requires
the same permission the SCP may prohibit; it is not a supported ownership
handoff for an existing deployment.

### Existing code bundle bucket

The module creates the code bundle bucket. Leave `create_code_bundle_s3_bucket` unset, or set it to `true`.

Set it to `false`, and set `existing_code_bundle_s3_bucket_arn`, only on a new stack's first apply, for a bucket this module has never managed. The bucket must be in the deployment region, because Lambda creates quarantine functions from it. The module then creates no bucket, lifecycle, policy, encryption, versioning, CORS, ABAC, or public-access resources. The caller owns those, and the bucket must allow the Braintrust origins. `s3_code_bundle_additional_allowed_origins` is rejected in this mode. `s3_additional_allowed_origins` still applies to the lambda responses bucket and does not change the existing code bundle bucket.

Use a bucket that holds only this deployment's code bundles and attachments. The API role gets the same whole-bucket read, write, and delete access it has on a module-created code bundle bucket.

Managed IAM grants that bucket's ARN. A standalone `modules/iam` call does too, when it is given the same `existing_code_bundle_s3_bucket_arn`, and the same `existing_code_bundle_s3_bucket_kms_key_arn` when that key is set. Both are in the IAM inputs hash, so the data-plane plan fails until the standalone call matches. The key must be in the deployment region. Leave it unset for SSE-S3.

The bucket ARN has no region. During plan, Terraform reads the bucket and rejects it when its region is not the deployment region. The identity that runs Terraform needs permission to read the bucket and its region.

Do not set `create_code_bundle_s3_bucket = false` on a stack that omitted this input, or that previously set it to `true`. Both already have a module-managed bucket. Terraform destroys that bucket and its configuration. It removes the lifecycle, policy, encryption, versioning, CORS, and public access block first. S3 then refuses to delete a non-empty bucket, so the apply fails with those settings already gone and the objects still in the bucket. Passing that same bucket as `existing_code_bundle_s3_bucket_arn` does not keep it. The address move and the downgrade warning are in [Migrating from v8 to v9](MIGRATION_V9.md).

## AI gateway

Every standard deployment runs the API on ECS and a private AI gateway in your VPC. There is no option to run without one or to use the hosted Braintrust gateway instead. The module creates an internal ALB and gateway ECS service, sets `GATEWAY_URL` on API ECS, and routes CloudFront `/v1/proxy` and Loop through it. The gateway infrastructure adds AWS charges.

Requests for Braintrust native inference models still go from the private gateway to the Braintrust gateway, which serves those models. Other model calls go from your VPC to the provider.

CloudFront `/v1/proxy` never routes to the API ECS load balancer. Existing deployments must finish the v7 ECS cutover before upgrading to v8. See [Migrating from v7 to v8](MIGRATION_V8.md).
Private data planes (`enable_private_dataplane = true`) route `/v1/proxy` to the gateway through the API ALB instead of CloudFront. The [private example](examples/braintrust-data-plane-private/README.md#private-request-paths) describes the request paths.
Terraform waits for the private gateway ECS service to reach steady state before caller updates.
The service uses the ALB `/health` check. A failed initial deployment leaves existing callers on their previous configuration.

The CloudFront private origin and the module-managed quarantine PrivateLink endpoint also wait for gateway ECS steady state.
Quarantine PrivateLink remains opt-in through `use_private_gateway_quarantine_proxy`.
The private gateway requires `ai_gateway_min_capacity` of at least one.

External EKS deployments do not create the API ECS or gateway services. Helm manages them in that mode.

The gateway's default API address is the private API ECS load balancer.
An API address from organization authentication replaces that default.
The API ECS service already exists in standard deployments. Its listener accepts traffic from the gateway task security group.
The listener uses HTTP by default or HTTPS with the configured API ALB certificate and domain.
This private address removes the dependency cycle between gateway startup and CloudFront cutover.
External EKS deployments configure the gateway API URL through Helm.

The gate checks service startup. It does not test authenticated inference or health across the complete PrivateLink path.
Caller-supplied network paths retain their own readiness requirements.
Existing deployments retain their resource addresses. The change adds one ingress rule for the gateway on the API ALB.
The separate gateway authorization map preserves the existing legacy rules and follows the separate Loop authorization maps in adjacent modules.

`ai_gateway_usage_signing_key = { arn = "<KMS key ARN>" }` enables signed Gateway
usage ingestion and grants the Gateway task `kms:Sign` for that key using RS256.
Use an RSA KMS key with `SIGN_VERIFY` usage whose key policy permits the Gateway task role.
The destination follows the data plane's API callback URL.
Use Gateway and API versions that support signed usage ingestion, and configure
`GATEWAY_USAGE_SIGNING_PUBLIC_KEY` on the receiving API through
`braintrust_api_extra_env_vars` with the matching base64-encoded SPKI public key before enabling the signer.
Leave this input `null` (the default) for organization-scoped private ingestion.

## Hosted voice sessions

Hosted voice sessions are enabled by default, except with external EKS or when
`braintrust_api_version_override` is set. A pinned stack opts in with
`enable_voice_sessions = true`, which requires API v2.24.0 or later. Set
`enable_voice_sessions = false` to disable voice.

Session creation (`POST /v1/project/*/simulated_user/*/session`) and WebSocket
connections (`GET /v1/voice_session/*/connect`) use the existing background API
pool alongside evals. Public deployments route these paths through CloudFront to
the API ALB. Private deployments route
them through both API ALB listeners. Existing client connectivity and network
authorization still apply. This module does not configure hosted voice for
external EKS.

Only background workers receive `VOICE_SESSION_WS_BASE_URL`, derived from the
public API domain (custom or generated CloudFront hostname), or the private API
HTTPS domain, with the `wss://` scheme. `WEB_CONCURRENCY` remains configurable.
The shared pool uses `braintrust_api_background_min_count` and
`braintrust_api_background_max_count`. When voice is enabled, it also receives a
120-second container stop timeout and a voice occupancy scaling target of 60%,
alongside existing resource policies.

Enabling voice accepts that routine scale-in and task rollouts can interrupt
active calls. Active sessions do not use ECS task scale-in protection. The default
300-second target deregistration delay is shorter than the 600-second call limit.
The 120-second container stop timeout allows finalization but does not guarantee
call completion.

Enabling voice requires a Terraform apply and a compatible API image; a data-plane
image update alone does not add these routes. The admission kill switch in
[braintrustdata/braintrust#26004](https://github.com/braintrustdata/braintrust/pull/26004)
is a separate API rollout and requires LaunchDarkly configuration. It does not
enable infrastructure or change this module's default.

Before enabling a deployment, verify session creation, WebSocket connection,
recordings, and call finalization during a background-task rollout while evals
continue to run. Live rollout and autoscaling validation are still required.

## Loop runtime

Loop runtime is optional. Enable it with this input:

```hcl
enable_loop_runtime = true
```

Restricted sandbox egress requires Loop runtime **2.16.0 or later**, which serves the proxy on port 4002.
The module selects the runtime image and matching MicroVM guest artifact by default.
Set `loop_runtime_version_override` to pin both to a specific release, such as `"v2.16.0"`.

Loop sends model requests to the private AI gateway.

Loop connects to MicroVM endpoints through an interface VPC endpoint in the main VPC.
The endpoint policy allows connections only to MicroVMs in the deployment account.
The public MicroVM endpoint remains available because AWS does not support its removal.

### Sandbox CA key

A compatible Loop runtime wraps sandbox certificate authorities with a dedicated KMS key, so it can restore a checkpoint with its original CA.
Either let the module create the key, or supply your own:

```hcl
create_loop_runtime_sandbox_ca_key = true
# or
existing_loop_runtime_sandbox_ca_kms_key = { arn = "arn:aws:kms:us-east-1:123456789012:key/..." }
```

The Loop task role may use the key only with the `braintrust-sandbox-ca` encryption context.
With a key set, it may also delete objects under `exo/sandbox-tls-authorities/` in the code-bundle bucket.
Don't set `LOOP_SANDBOX_CA_KMS_KEY` in `loop_runtime_extra_env_vars`; the module rejects it because that path grants no key access.

The module-created key lives independently of `enable_loop_runtime` and has `prevent_destroy`.
Changing `create_loop_runtime_sandbox_ca_key` back to `false` fails the plan, because deleting the key makes checkpoints that depend on it unrestorable.
To keep the same key but manage it yourself, set `create_loop_runtime_sandbox_ca_key = false` and `existing_loop_runtime_sandbox_ca_kms_key` to the key's ARN, and remove the key from state before you plan:

```bash
terraform state rm 'module.braintrust-data-plane.module.loop_runtime_sandbox_ca_key.aws_kms_key.sandbox_ca[0]'
```

Use the module name from your configuration in place of `braintrust-data-plane`.
The key stays in AWS after removal from state.
Schedule its deletion in KMS only after no checkpoint needs it.

### Sandbox isolation

The module creates a dedicated sandbox VPC with no outbound route.
Sandboxes reach the Loop runtime proxy through a PrivateLink endpoint on port 4002; the proxy authorizes each request, and DNS Firewall allows only the endpoint hostname.
`loop_runtime_sandbox_egress_mode` is deprecated and only accepts `"restricted"`.
The original three connector subnets keep their availability zones and CIDRs during upgrades; three additional subnets place the endpoint in the main VPC's availability zones.
The security group declares TCP/UDP port 53 egress to `169.254.169.253` and the VPC's primary IPv4 CIDR address plus two.
[AmazonProvidedDNS traffic is not filtered by ordinary VPC security groups](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html); the managed DNS firewall restricts permitted names.

For a module-managed sandbox VPC, `loop_runtime_sandbox_vpc_cidr` defaults to
`"10.255.0.0/16"`. You can choose an IPv4 CIDR from `/16` through `/21`, for example:

```hcl
loop_runtime_sandbox_vpc_cidr = "10.255.0.0/21"
```

The module creates six `/24` subnets at offsets 1 through 6 within that CIDR:
three connector subnets followed by three egress gateway endpoint subnets.
The default preserves the existing VPC and subnet CIDRs. Changing the CIDR on an
existing deployment replaces the sandbox VPC and subnets and interrupts sandbox
connectivity. This input is ignored when supplying an existing sandbox VPC.

You can supply a dedicated sandbox VPC with these inputs:

```hcl
loop_runtime_sandbox_existing_vpc_id                  = "vpc-0123456789abcdef0"
loop_runtime_sandbox_existing_private_subnet_1_id     = "subnet-0123456789abcdef0"
loop_runtime_sandbox_existing_private_subnet_2_id     = "subnet-0123456789abcdef1"
loop_runtime_sandbox_existing_private_subnet_3_id     = "subnet-0123456789abcdef2"
loop_runtime_sandbox_manage_existing_vpc_dns_firewall = true
```

The module verifies that each subnet belongs to the supplied VPC.
It creates the sandbox security group and the egress gateway endpoint there.
At least one supplied subnet must share an availability zone with the main VPC's private subnets.
With `loop_runtime_sandbox_manage_existing_vpc_dns_firewall = true`, the module allows the created endpoint's hostname and blocks all other names in the supplied VPC during the same apply.
These restrictions apply to the entire VPC; use a dedicated sandbox VPC.
The flag defaults to `false`, leaving DNS policy to the caller; port 53 resolver allowances are declared in both cases.

Do not use the sandbox VPC for access to internal services. Untrusted code can use that access.
The caller controls routes and, when DNS Firewall management is disabled, must restrict DNS to `loop_runtime_sandbox_egress_gateway_dns_name` before using the sandboxes.

### Firecracker Sandbox Service

Sandbox Service is an optional private EKS worker fleet. Loop Runtime stays on
ECS. This module requires AWS provider 6.37.0 or later; run `terraform init -upgrade`
when upgrading an older provider lock.

The Sandbox Service worker image, guest image and chart are pinned together in
`modules/sandbox-service/VERSIONS.json`. Workers only prewarm a digest-pinned
guest image, so `lock_versions` also records the `codex-runtime` digest of the release. `loop_runtime_version_override` doesn't
change them. The installer is part of this module; its Helm and Python dependency
pins live in `modules/sandbox-service/installer/VERSIONS.json`.
Use compatible API and Loop versions when overriding release versions.

Three flags control the sandbox backend. Each has one job, and they have no
effect while `enable_loop_runtime` is false:

| Input | Default | Job |
| --- | --- | --- |
| `create_sandbox_service` | `true` | Deploy the Firecracker fleet (EKS cluster, workers and installers) |
| `enable_sandbox_service` | `true` | Run Loop's sandboxes on the fleet; requires `create_sandbox_service` |
| `create_loop_runtime_microvm` | `false` | Create the Lambda MicroVM sandbox infrastructure; `false` requires `enable_sandbox_service` |

Every chat on Sandbox Service gets a fresh sandbox. Lambda files and running
processes are not migrated.

**Fresh start.** Enabling Loop uses the fleet by default. One apply; no Lambda
sandbox infrastructure is created:

```hcl
enable_loop_runtime = true
```

**Migration from Loop on Lambda MicroVMs.** Pin the v7 behavior before upgrading
to v8, then migrate in three applies so running MicroVMs are not attached when
their network is removed. [MIGRATION_V8.md](MIGRATION_V8.md) has the exact values
for each step:

1. Pin `create_sandbox_service = false`, `enable_sandbox_service = false` and
   `create_loop_runtime_microvm = true`, then upgrade.
2. `create_sandbox_service = true`. The fleet runs beside the MicroVMs and Loop
   keeps using Lambda.
3. `enable_sandbox_service = true`. Loop switches. Setting it back to `false`
   returns Loop to Lambda without recreating anything.
4. After the MicroVMs expire (`loop_runtime_microvm_maximum_duration_seconds`,
   8 hours by default), `create_loop_runtime_microvm = false`.

Recreating the Lambda sandbox infrastructure later gives fresh sandboxes; it
cannot recover earlier environments.

With `create_vpc = true`, the module creates three dedicated worker subnets in
the main VPC, using address blocks 4, 5 and 6 of its eight equal CIDR divisions.
They share the existing NAT route and have a separate network ACL. Existing
application subnets keep their addresses. The ACL permits cluster traffic,
Loop's worker API and Kubernetes discovery, the private egress proxy, public
HTTPS and the required runtime and Lambda ephemeral return ports. Security groups further
restrict individual callers. Guest DNS, metadata and network policy are enforced
by the worker; subnet ACLs do not provide those controls.

With `create_vpc = false`, supply three dedicated private subnets in the main
VPC, one per Availability Zone. Keep them separate from the application subnets.

```hcl
sandbox_service_existing_private_subnet_1_id = "subnet-0123456789abcdef0"
sandbox_service_existing_private_subnet_2_id = "subnet-0123456789abcdef1"
sandbox_service_existing_private_subnet_3_id = "subnet-0123456789abcdef2"
```

You manage routes, NAT or equivalent outbound connectivity, and VPC DNS support.
Allow private runtime connectivity and outbound HTTPS for images, AWS APIs
and release artifacts.

<a id="sandbox-service-network-acls"></a>

**Network ACLs for existing VPCs.** By default, the module creates one dedicated
network ACL for all three supplied subnets when it provisions the fleet, even
before Loop switches to it. The module manages security groups regardless of
who manages the ACL.

- **Use the module ACL.** All three subnets must initially use the VPC default
  ACL. The module replaces those associations even if you customized the
  [default ACL rules](https://docs.aws.amazon.com/vpc/latest/userguide/default-network-acl.html).
  Review the traffic restrictions above before applying.
- **Keep your own ACLs.** Set `sandbox_service_manage_existing_subnet_network_acl = false`
  in the data plane module call before upgrading. Allow the traffic described
  above. An existing custom ACL on any of the three subnets blocks adoption.
- **Transfer ownership.** Review the VPC default ACL first. It governs traffic
  during the handoff. In the owning stack, release only the sandbox subnet
  associations to the default ACL. Keep the subnets and routes. Remove any
  `false` override in the data plane, then run a fresh `terraform plan`.

After adoption, opting out, removing the fleet, or downgrading to a version
without this feature returns the subnets to the VPC default ACL. Terraform
does not restore a previous custom ACL. Switching backends alone keeps the
ACL in place while the fleet exists.

The default workers use `c8id` instances with nested virtualization and local
NVMe storage. EKS tries the configured types in order, and the default starts
with `c8id.2xlarge`; the larger sizes are capacity fallbacks. Regions without
`c8id`, such as eu-west-1, can set `sandbox_worker_instance_types` to `m8id` or
`r8id` sizes, which have the same features. This adds EKS, EC2 and interface endpoint costs.

By default, Sandbox Service stores filesystem checkpoints in a dedicated private
S3 bucket that the module creates when Loop and `create_sandbox_service` are on.
Lambda MicroVMs do not use it. The default lifecycle rule expires checkpoints
after 14 days (`sandbox_checkpoint_retention_days`) and keeps shared base-image
chunks. Expired checkpoints start fresh sandboxes. Drain workers before removing
the fleet. S3 refuses to delete the bucket while it contains objects.

To reuse a bucket this module has never managed, set
`existing_sandbox_filesystems_bucket_arn`. If the ARN is unknown until apply,
also set `create_sandbox_filesystems_bucket = false` so Terraform can plan the
bucket resources. For example, when the caller creates the bucket in the same
apply, pass these inputs in the data plane module block.

```hcl
create_sandbox_filesystems_bucket       = false
existing_sandbox_filesystems_bucket_arn = aws_s3_bucket.checkpoints.arn
```

These settings can stay in place while Loop Runtime or Sandbox Service creation
is disabled. The caller manages the bucket. To match the module defaults:

- Expire only `sandbox-filesystems/sandbox-checkpoints-v1/` objects after 14 days.
  Expiring all of `sandbox-filesystems/` also deletes shared base-image chunks.
- Abort incomplete multipart uploads after one day across the bucket.
- Enforce TLS with a bucket policy that denies requests with
  `aws:SecureTransport = false`. Enable all four S3 Block Public Access settings
  and use `BucketOwnerEnforced` object ownership.

Leave `existing_sandbox_filesystems_bucket_kms_key_arn` unset for SSE-S3 or set
it to the bucket's customer-managed KMS key ARN for SSE-KMS. Workers restore
checkpoints using the full URI `s3://<bucket>/sandbox-filesystems`, so changing
the bucket name changes the checkpoint store.

**Do not switch a module-created bucket to caller ownership with these inputs.**
Terraform plans to destroy the managed bucket and its configuration. Even if S3
blocks deletion of a nonempty bucket, Terraform can remove its configuration first.

For optional private operator access, set `sandbox_service_operator_role_arn`
and authorize the operator host through `sandbox_service_authorized_security_groups`.
Managed subnet ACLs admit operator hosts in the application subnets; callers
using other network paths must allow them in their subnet ACLs.
Caller-provided permissions boundaries must allow the sandbox roles' EKS,
autoscaling, DNS, registry and secret-provisioning permissions. The managed-BYOC
reference permission contract does not currently support this installer: its
EKS access restrictions and runtime boundary require a separate update.
Terraform invokes the module's installer Lambdas directly to reach the private
cluster. Worker hardware changes replace the pool and stop running sandboxes. See [Sandbox Service](modules/sandbox-service/README.md) for ownership,
upgrade and deletion behavior.

## Useful scripts

### dump-logs.sh

This script will dump the logs for the given deployment and services to the `logs-<deployment_name>` directory. This is useful for debugging issues with the data plane and sharing with the Braintrust team.

```bash
# ./scripts/dump-logs.sh <deployment_name> [--minutes N] [--service <svc1,svc2,...|all>]

./scripts/dump-logs.sh bt-sandbox
Fetching logs for the last 60 minutes for braintrust-api...
Fetching logs for the last 60 minutes for braintrust-api-ingest...
Fetching logs for the last 60 minutes for braintrust-api-background...
Fetching logs for the last 60 minutes for brainstore...
✅ Saved logs for brainstore to logs-bt-sandbox/brainstore.log
✅ Saved logs for braintrust-api to logs-bt-sandbox/braintrust-api.log
✅ Saved logs for braintrust-api-ingest to logs-bt-sandbox/braintrust-api-ingest.log
✅ Saved logs for braintrust-api-background to logs-bt-sandbox/braintrust-api-background.log
```

### create-service-linked-roles.sh

Required for new AWS accounts to ensure IAM service-linked roles are created.

```bash
./scripts/create-service-linked-roles.sh
```

### VPCs

This module creates two VPCs by default, three if Loop is enabled:

- `main` VPC: This is the main VPC that contains the Braintrust services.
- `quarantine` VPC: This is a "quarantine" VPC where user defined functions run in an isolated environment. The Braintrust API server spawns lambda functions in this VPC.

#### Dedicated API task subnets

To add IP capacity to a module-managed VPC (`create_vpc = true`), keep your
deployed `vpc_cidr` and add a separate private IPv4 `/19` in your existing module
block. This example assumes the deployment already uses `10.175.0.0/21`.

```hcl
vpc_cidr                    = "10.175.0.0/21"
vpc_api_task_secondary_cidr = "10.175.32.0/19"
```

Choose a `/19` that does not overlap existing VPC CIDRs or conflict with routes.
Review the Terraform plan before applying. The module adds three private `/21`
subnets, one per API availability zone, and rolls the query, ingest, and
background ECS services onto them. The API load balancer stays on its original
subnets.

#### VPC endpoints

The module creates these AWS service endpoints in VPCs it manages:

| Service | Type | Created when | Private DNS |
| --- | --- | --- | --- |
| S3 | Gateway | Always, in both main and quarantine VPCs when created; attached to their private route tables | Not applicable |
| SSM (`ssm`, `ssmmessages`, `ec2messages`) | Interface | Main VPC with `enable_brainstore_ec2_ssm = true` (default `false`) and `create_ssm_vpc_endpoints = true` (default `true`) | Enabled |
| Secrets Manager | Interface | Main VPC with `create_secrets_manager_vpc_endpoint = true` (default `true`) | Enabled |

SSM and Secrets Manager endpoints span all three private subnets and share a
security group allowing HTTPS (TCP 443) from the VPC CIDR. Private DNS lets
existing SDK and CLI calls use the endpoints without URL overrides. Interface
endpoint charges apply.

To keep Brainstore SSM access enabled while supplying your own SSM connectivity,
set `enable_brainstore_ec2_ssm = true` and `create_ssm_vpc_endpoints = false`.
This opts out of all three module-managed SSM endpoints without changing the
Brainstore SSM IAM permissions. Provide reachable customer-managed endpoints
(including DNS and security groups) or outbound HTTPS access to SSM. Disabling
this option on an existing deployment removes its module-managed SSM endpoints.
The shared endpoint security group remains while Secrets Manager needs it.
S3, Secrets Manager, and quarantine endpoints are unaffected. The option has no
effect when `create_vpc = false`.

Secrets Manager is enabled by default independently of SSM. Upgrading a deployment
with a module-managed main VPC adds the endpoint and redirects regional Secrets
Manager calls through it. Set `create_secrets_manager_vpc_endpoint = false` to
retain the previous network path and avoid the additional endpoint charges.
The option has no effect when `create_vpc = false`.
The module does not create these AWS service endpoints inside supplied existing
VPCs. With `create_vpc = false`, it can still create an S3 endpoint in a separate,
module-managed quarantine VPC.

### Quarantine LLM calls through PrivateLink

PrivateLink connects quarantine LLM requests to the gateway through an internal NLB and interface endpoint.
NLB and interface endpoint charges apply. Other outbound connectivity remains necessary.

| Deployment mode | PrivateLink selection |
| --- | --- |
| Public | `use_private_gateway_quarantine_proxy = true`, with quarantine enabled and the global gateway origin disabled. |
| Private | `create_quarantine_api_access = true`, with quarantine enabled. |

The [private example](examples/braintrust-data-plane-private/README.md#existing-vpcs) lists existing VPC inputs and network requirements.

In public mode, verify that the fallback is reachable before you disable PrivateLink.
Before a downgrade without existing VPC support, disable PrivateLink on a compatible version in public mode.

### Existing ElastiCache subnet group

By default, the module creates an ElastiCache subnet group from the three main
VPC private subnets. To reuse a customer-managed group, set:

```hcl
existing_elasticache_subnet_group_name = "my-redis-subnet-group"
```

The group must already exist in the deployment region and belong to the data
plane VPC. The module uses its name without creating or managing the group or
its subnet membership. This works with both the legacy Redis cluster and
`use_redis_replication_group = true`.

Leaving `existing_elasticache_subnet_group_name` unset preserves the managed subnet
group and Redis, moving only the group's Terraform address to
`module.redis.aws_elasticache_subnet_group.main[0]`. Downgrading the module on
Terraform 1.10 or newer automatically moves the address back without replacing
the group.

Setting a different subnet-group name replaces the Redis cluster or replication
group and causes downtime; review the plan before applying. Terraform updates the
Redis URL secret with the replacement endpoint. ECS (API, gateway, Loop) pins the
secret version in task `valueFrom`, and Brainstore/bastion pin it in user data, so
the new version forces task-definition updates and instance refresh. Lambdas that
embed `redis_host` update during the apply.

Switching to an external group also removes the old module-managed subnet group.
Do not set this input to the module's own group name to transfer ownership: that
would schedule the still-used group for deletion. Keeping the existing managed
group requires leaving this input unset.

### Existing Redis endpoint

A new stack can use an existing Redis endpoint for cache and Brainstore
transaction ids, and skip creating a second cluster:

```hcl
create_redis         = false
existing_redis_host  = "redis.example.internal"
existing_redis_port  = 6379
```

The endpoint is a hostname with no scheme and no port, on a port from 1 to
65535. The module stores `redis://host:port` in the Redis URL secret. API,
gateway, Brainstore, and Lambda clients keep using that secret or the host and
port taken from it. `use_redis_replication_group` must stay false, and
`existing_elasticache_subnet_group_name` must stay unset. This path does not
create an ElastiCache cluster, replication group, subnet group, security
group, or ingress rule.

If you use the CloudWatch companion with an existing Redis endpoint, set
`enable_elasticache_alarms = false` on the companion module and monitor Redis
separately. The `monitoring_contract.elasticache` object keeps both fields,
with `cache_cluster_id` and `cache_node_id` set to null.

The module does not modify the existing Redis security group and does not
import an existing cluster. When `create_redis` is false, the module creates
no Redis ingress rules. Allow TCP on `existing_redis_port` from the security
groups that call Redis:

- `api_security_group_id` for API tasks and service Lambdas. Service Lambdas
  use this group.
- `brainstore_security_group_id` for Brainstore instances.
- `gateway_task_security_group_id` for gateway tasks.
- `loop_runtime_task_security_group_id` for Loop runtime tasks, when `enable_loop_runtime` is true.
- `remote_support_security_group_id`, when
  `enable_braintrust_support_shell_access` is true.

Set `create_redis` to false only on a new stack's first apply. Setting it to
false on a stack that already applied the module Redis destroys that cluster.

An upgrade that still creates Redis moves the gateway ingress rule to
`module.gateway_ecs[0].aws_vpc_security_group_ingress_rule.cache_allow_ingress_from_gateway_tasks[0]`.
The rule is unchanged. The previous module revision reverses that index in
place.

A stack applied with `create_redis = false`, then planned with a module that
does not have that input, creates its own ElastiCache cluster after the
unsupported inputs are removed.

### Tagging and Naming

If you have requirements to add custom tags to resources created by the module, you can do so by setting the `default_tags` variable on the AWS provider. The example directory [`examples/braintrust-data-plane`](examples/braintrust-data-plane) shows how to do this.

Example:

```hcl
provider "aws" {
  default_tags {
    tags = {
      YourCustomTag = "<your-custom-value>"
    }
  }
}
```

The `deployment_name` variable is also used to prefix the names of the resources created by the module wherever possible. It will also be applied as a tag named `BraintrustDeploymentName` to all resources created by the module.

#### IAM ownership tag

Release `v7.3.0` tags every IAM role, managed policy and instance profile that the module creates with `BraintrustIAMOwner = "braintrust"`. We use it to tell module-managed IAM apart from IAM that you create yourself. The module reserves the key, so it rejects `BraintrustIAMOwner` in `custom_tags` at plan time in any letter case. Don't change the tag by hand. See [Migrating to v7](MIGRATION_V7.md#v730-iam-ownership-tag) for the upgrade steps.

### CloudFront origin timeouts

Public deployments use `cloudfront_origin_read_timeout` for all CloudFront origins. It defaults to 120 seconds and accepts 1–600 seconds; values above your account's CloudFront quota require an approved increase. `cloudfront_origin_connection_attempts` controls the number of attempts for the same origins. It defaults to 3 and accepts 1, 2, or 3. AWS may require 1 attempt when using a higher read timeout. These settings have no effect in private data plane or external EKS mode, where the module does not create CloudFront.

### CloudFront Access Logging

If you need to enable CloudFront standard access logging, you can configure it independently by referencing the `cloudfront_distribution_arn` output from the module. This approach gives you full flexibility over the logging configuration without requiring changes to the module itself.

See the [`examples/cloudfront-logging`](examples/cloudfront-logging) directory for a complete example showing how to set up V2 logging to S3.

### VPC Flow Logs

VPC Flow Logs are disabled by default and only apply to VPCs this module creates (`create_vpc = true` / a module-managed quarantine VPC). Configure the main and quarantine VPCs separately via `main_vpc_flow_log` and `quarantine_vpc_flow_log`.

When enabled, logs go to one of:

- **Customer S3 bucket** — set `destination_arn` to the bucket ARN. Attach a destination policy that grants `delivery.logs.amazonaws.com` `s3:PutObject` and `s3:GetBucketAcl` *before* enabling Flow Logs. `CreateFlowLogs` can succeed even when delivery is denied, so a missing policy looks like an empty bucket.
- **Module-managed S3 bucket** — leave `destination_arn` null. The module creates a `bucket_prefix` bucket with Bucket owner enforced ownership, SSE-KMS using the data-plane key, a log-delivery policy (no `x-amz-acl` condition), and object expiration from `retention_in_days` (set `0` to skip expiration). This bucket does not set `force_destroy`. After Flow Logs have written objects, setting `enabled = false`, changing destination, or destroying the stack fails with `BucketNotEmpty`. That is intentional: the module will not empty audit logs. To delete the logs, empty the bucket (or wait for lifecycle expiration) and apply. To keep the logs when disabling or changing destination (stack stays up), remove the managed bucket and its companion resources from Terraform state, then apply. The data-plane KMS key is left in place, so the objects stay readable.

  Full stack destroy is different. The module-created key uses a 7-day pending-deletion window and is unusable while pending, so retained objects become permanently unreadable unless you also keep that key. Before destroy, remove the key and its alias from state (`module.kms[0].aws_kms_key.braintrust` and `module.kms[0].aws_kms_alias.braintrust` when this module is the root) along with the bucket. Or encrypt the destination with an externally managed CMK from the start (`kms_key_arn` on the flow-log object, or this module's `kms_key_arn` input). Or copy/re-encrypt the objects to another key before destroy.
- **CloudWatch Logs** — set `destination_type = "cloud-watch-logs"`. Pass a bare log-group ARN if you bring your own (no trailing `:*`; the module strips that suffix if present). The module creates an IAM role with an inline delivery policy, matching the rest of this module.

Module-managed destinations are encrypted with the data-plane KMS key (`kms_key_arn` input, or the key this module creates). You do not pass this module's `kms_key_arn` output back into `main_vpc_flow_log` — that is a cycle. Override `kms_key_arn` on the flow-log object only when using a different CMK. That custom key must allow the service principal for the destination: `delivery.logs.amazonaws.com` for S3, or `logs.<region>.amazonaws.com` for a CloudWatch log group. Otherwise delivery fails after `CreateFlowLogs` succeeds.

Similarly, don't pass a resource that reads one of this module's role ARN outputs back in as `kms_key_arn` or another input that shapes IAM policies. Every role depends on those inputs, so that is a cycle on v8. Grant by condition instead, as [Before you upgrade](MIGRATION_V8.md#dont-feed-a-role-arn-back-into-the-module) shows.

```hcl
main_vpc_flow_log = {
  enabled         = true
  traffic_type    = "ALL"
  destination_arn = "arn:aws:s3:::my-flow-logs-bucket"
}

quarantine_vpc_flow_log = {
  enabled          = true
  destination_type = "cloud-watch-logs"
}
```

### S3 Server Access Logging

S3 server access logging is disabled by default. Enable it to deliver access logs from the brainstore, code-bundle, and lambda-responses buckets to an S3 bucket you own. This is commonly used for audit and compliance requirements.

Enable logging in this order. The destination policy must already be in place before you set `s3_server_access_logging`; this module only configures the source buckets and cannot depend on a policy you manage outside it.

1. Create the destination bucket (same AWS account and region as the data plane). It must not have Object Lock or Requester Pays enabled, and default encryption must be SSE-S3 (AES256). SSE-KMS prevents Amazon S3 from delivering logs you can decrypt.
2. Deploy the data plane (or use an existing deployment) so the source bucket name outputs are available.
3. Attach a bucket policy on the destination bucket that grants `s3:PutObject` to `logging.s3.amazonaws.com` (see below). Restrict access to the destination bucket; access logs can include object keys and requester information.
4. Only after that policy is applied, set `s3_server_access_logging` and apply again. Use the same prefix as the destination policy `Resource` path (`braintrust/` in the example below). If you omit `prefix`, the module defaults to `<deployment_name>/`, and the policy path must match that instead. Per-bucket suffixes (`brainstore/`, `code-bundle/`, `lambda-responses/`) are appended under the prefix; `braintrust/*` already covers them, so no extra policy statements are needed.

```hcl
s3_server_access_logging = {
  bucket = "your-audit-logs-bucket"
  prefix = "braintrust/"
}
```

Use the `brainstore_s3_bucket_name`, `code_bundle_s3_bucket_name`, and `lambda_responses_s3_bucket_name` outputs for the source bucket names in the destination policy. The `Resource` prefix must match `s3_server_access_logging.prefix` (default `<deployment_name>/` when omitted). Any `Deny` statements on the destination bucket must not block log delivery.

```hcl
data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "s3_server_access_logs" {
  statement {
    sid    = "S3ServerAccessLogsPolicy"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["logging.s3.amazonaws.com"]
    }

    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::your-audit-logs-bucket/braintrust/*"]

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values = [
        "arn:aws:s3:::${module.braintrust-data-plane.brainstore_s3_bucket_name}",
        "arn:aws:s3:::${module.braintrust-data-plane.code_bundle_s3_bucket_name}",
        "arn:aws:s3:::${module.braintrust-data-plane.lambda_responses_s3_bucket_name}",
      ]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_s3_bucket_policy" "s3_server_access_logs" {
  bucket = "your-audit-logs-bucket"
  policy = data.aws_iam_policy_document.s3_server_access_logs.json
}
```

Logs are written with a date-partitioned key format:

`<prefix><bucket-role>/<SourceAccountId>/<SourceRegion>/<SourceBucket>/<YYYY>/<MM>/<DD>/...`

For example, `braintrust/brainstore/<account>/<region>/<bucket>/2026/08/12/...`. First log delivery can take a few hours after you enable logging.

### Using an Existing VPC

Both public and private modes support existing main and quarantine VPCs, including mixed configurations.
The [existing VPC section](examples/braintrust-data-plane-private/README.md#existing-vpcs) lists inputs, subnet requirements, and customer responsibilities.

## Development Setup

This section is only relevant if you are a contributor who wants to make changes to this module. All others can skip this section.

1. Clone the repository
2. Install [mise](https://mise.jdx.dev/about.html):

  ```bash
  curl https://mise.run | sh
  echo 'eval "$(mise activate zsh)"' >> "~/.zshrc"
  echo 'eval "$(mise activate zsh --shims)"' >> ~/.zprofile
  exec $SHELL
  ```

3. Run `mise install` to install required tools
4. Run `mise run setup` to install pre-commit hooks
