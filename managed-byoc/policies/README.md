# IAM policy reference

[Back to overview](../README.md#start-here)

Use the attachment map to review effective grants. Braintrust's generated
CloudFormation package fills in the names, paths, and inputs below. They explain
the resulting resources; customers do not need to substitute these placeholders
or rename resources for review or installation.

## Role attachment model

| Role | Boundary | Attached policies |
| --- | --- | --- |
| `BraintrustDeploymentRole-<BOOTSTRAP_NAME>` | None | Seven deployment policies below; customer-disable inline policy only when activation is disabled |
| `BraintrustObserverRole-<BOOTSTRAP_NAME>` | None | [inspection-policy.json](inspection-policy.json) and [inspection-services-policy.json](inspection-services-policy.json) |
| `BraintrustDiagnosticsRole-<BOOTSTRAP_NAME>` | None | Both inspection policies and [diagnostics-policy.json](diagnostics-policy.json), always attached; trust gates access |
| Runtime roles created by Terraform | [runtime-permissions-boundary.json](runtime-permissions-boundary.json) | Module policies for each workload |

Identity policies grant role capabilities. The runtime boundary limits delegated
workload grants; it is not attached to management roles and grants no access itself.
The [SCP](../guardrails/README.md) protects selected account safeguards rather
than repeating each role's restrictions.

The runtime boundary permits `lambda:ListVersionsByFunction` and
`lambda:ListAliases` for the optional quarantine version pruner. Its workload
policy limits those reads to functions tagged `BraintrustQuarantine=true`.

Inspection uses read families where safe. EC2 user data, launch configuration
contents, and ECS task definitions are excluded from inspection and added only
by Diagnostics. Names, tags, stack outputs, and task overrides must not contain
secrets or customer payloads; permitted metadata APIs expose them. Some AWS
console pages need content reads that Observer does not have. Use the permitted
CLI/API calls instead of broadening access for console convenience.

Inspection covers data-plane infrastructure, including networking, capacity,
quotas, and EKS metadata.
Scheduler inspection includes target configuration and input. Keep secrets and
customer payloads out of schedule input; metadata access is not a content filter.

Do not grant bootstrap roles or workload role sessions independent permissions
through resource policies. Such grants can bypass implicit identity or boundary
limits. See [AWS policy evaluation](https://docs.aws.amazon.com/IAM/latest/UserGuide/access_policies_boundaries.html).
The customer controls those policies and must review their interaction with
the attached IAM grants.

Keep the module's legacy `enable_braintrust_support_logs_access` and
`enable_braintrust_support_shell_access` options `false`; they create an
access path outside this model.

## Deployment policy files

Seven managed policies attach to one role to stay within AWS document limits.
Statement IDs in this reference label permissions for review. The generated
package omits those optional labels from managed policies to fit AWS size limits;
actions, resources, and conditions are unchanged.

| File | Purpose |
| --- | --- |
| [deployment-infrastructure-policy.json](deployment-infrastructure-policy.json) | Service lifecycle, networking, delegated IAM, and data-plane key administration |
| [deployment-data-policy.json](deployment-data-policy.json) | State, operation records, bucket configuration, and required secrets |
| [deployment-workload-policy.json](deployment-workload-policy.json) | Lambda configuration/hooks, monitoring, and ordinary log configuration |
| [deployment-diagnostics-policy.json](deployment-diagnostics-policy.json) | Capability-gated Diagnostics trust updates, logging verification metadata, and protection of the owning bootstrap stack |
| [deployment-eks-policy.json](deployment-eks-policy.json) | Scoped EKS management |
| [deployment-service-linked-roles-policy.json](deployment-service-linked-roles-policy.json) | Creation of eleven exact AWS default service-linked roles |
| [deployment-services-policy.json](deployment-services-policy.json) | IAM ownership-tag reads, bounded Scheduler lifecycle and role passing, metrics-only OAM source links |

Deployment can read bucket replication configuration and secret resource policies
for Terraform refresh. It does not grant `s3:PutReplicationConfiguration` or
`secretsmanager:PutResourcePolicy`. Previously issued bootstraps retain their
issued permissions; these omissions add no SCP denies.

When `DiagnosticsActivationEnabled=false`, bootstrap also installs
[customer-disable-policy.json](customer-disable-policy.json) as the
`CustomerDiagnosticsActivationControl` inline policy on Deployment. It explicitly
denies updates to this bootstrap's Diagnostics trust. It is not an eighth managed
policy and is absent when activation is enabled.

Deployment remains privileged. Broad EC2, RDS, and SQS lifecycle permissions
include service-returned content such as console output, database logs, and queue
messages. They are not a read-only or data-blind identity. CloudWatch log-event
reads and interactive ECS/SSM entry are not granted. Ordinary log management
excludes the diagnostic transcript group.

Lambda invocation is limited to prefixed `MigrateDatabaseFunction`,
`QuarantineWarmupFunction`, and `BrainstoreDeployment` hooks, unqualified or
at `$LATEST`, plus Sandbox Service installer and `BrainstorePoolDeployment`
functions at `$LATEST`. It does not allow arbitrary function invocation.

### Sandbox Service and S3 Express

Sandbox Service runs isolated code execution on a dedicated EKS cluster.
Deployment can create access entries on matching Sandbox clusters:

- The Sandbox installer role can receive `AmazonEKSClusterAdminPolicy` at
  cluster scope to install and maintain the service.
- Loop's task role receives only the `braintrust:sandbox-worker-node-readers`
  Kubernetes group for worker discovery. It receives no EKS admin policy.
- Pod Identity associations and role passing are restricted to Sandbox clusters
  and prefixed Sandbox runtime roles. The module supplies each role's workload
  permissions and Kubernetes authorization.

The runtime boundary permits Sandbox roles to manage their internal DNS records,
scale node groups with matching cluster ownership tags, and write matching TLS
secrets. Its additional discovery grants cover the installer, nodes, autoscaler,
and DNS controller. These are workload grants, not standing human cluster access.

For optional Brainstore S3 Express storage, Deployment can create and configure
matching directory buckets and usage access points. Its `s3express:CreateSession`
grant also permits read/write sessions on matching directory buckets, allowing
direct object access. The runtime boundary permits `s3express:CreateSession` on
those buckets and access points; a workload still needs its own IAM grant. This
ceiling is not restricted to a particular runtime role.
The SCP blocks directory-bucket deletion. Including these permissions neither
enables S3 Express nor establishes support for its teardown in every deployment
workflow; confirm lifecycle support before enabling it.

Sandbox filesystem checkpoints use a separate, general-purpose S3 bucket.
Retain-data deprovisioning preserves that bucket and its controls when present;
the customer SCP also blocks its deletion. Checkpoint storage and S3 Express
are independent features. These additions do not change Observer or Diagnostics
permissions.

### Brainstore dedicated compute

Optional Brainstore dedicated compute runs reader pools as ECS services on
EC2 hosts in the `<MANAGED_RESOURCE_PREFIX>*-dedicated-pools` cluster. The data
plane creates, resizes, routes and removes pools at runtime, so the runtime
boundary permits:

- ECS service management, container-instance registration and the ECS agent's
  task reporting on resources of that cluster and its task definition families
- Target group and listener-rule management on `bstr-*` target groups and
  `<MANAGED_RESOURCE_PREFIX>*-pools-*` load balancers
- Capacity changes on `<MANAGED_RESOURCE_PREFIX>*-brainstore-pool-*` Auto
  Scaling groups
- Task definition registration, ECS, Elastic Load Balancing and Auto Scaling
  reads, and CloudWatch metric reads for pool usage
- Passing prefixed roles to `ecs-tasks.amazonaws.com`, alongside Lambda

`bstr-*` target group names carry no prefix, so that ceiling covers every
bootstrap in the account. Module workload policies scope each grant to one data
plane. Deployment reads the public ECS-optimized AMI parameter for pool hosts.
These additions do not change Observer or Diagnostics permissions.

### Approved service-linked roles

Deployment may create these account-wide AWS roles as needed. Each grant requires
both the exact default role ARN and the matching `iam:AWSServiceName`; no custom
suffixes, other accounts, Spot, or EKS Fargate roles are included.

| AWS service name | Default role |
| --- | --- |
| `autoscaling.amazonaws.com` | `AWSServiceRoleForAutoScaling` |
| `ecs.amazonaws.com` | `AWSServiceRoleForECS` |
| `ecs.application-autoscaling.amazonaws.com` | `AWSServiceRoleForApplicationAutoScaling_ECSService` |
| `elasticache.amazonaws.com` | `AWSServiceRoleForElastiCache` |
| `elasticloadbalancing.amazonaws.com` | `AWSServiceRoleForElasticLoadBalancing` |
| `lambda.amazonaws.com` | `AWSServiceRoleForLambda` |
| `ops.apigateway.amazonaws.com` | `AWSServiceRoleForAPIGateway` |
| `rds.amazonaws.com` | `AWSServiceRoleForRDS` |
| `vpcorigin.cloudfront.amazonaws.com` | `AWSServiceRoleForCloudFrontVPCOrigin` |
| `eks.amazonaws.com` | `AWSServiceRoleForAmazonEKS` |
| `eks-nodegroup.amazonaws.com` | `AWSServiceRoleForAmazonEKSNodegroup` |

These roles belong to their AWS services, remain outside data-plane teardown, and do not
expand human access. EKS permissions do not by themselves provide a deployment
recipe or Kubernetes authorization.

## Scheduler and metric sharing

The bootstrap's service policies grant Scheduler and metric-sharing
permissions. Upgrading the data-plane module does not update these grants.

### Scheduler

Deployment can create, read, update and delete schedules whose names start with
the managed prefix, in the registered account and Region. Schedule groups are
managed under that prefix; the schedule ARN permits prefixed jobs in any group,
including the default group. Both human roles can inspect those schedules.

Deployment can also delete any schedule in a schedule group whose name starts
with the managed prefix, whatever the schedule is named. AWS requires this
permission to delete a schedule group, including an empty one. The grant is
delete-only. It does not let Deployment create, read or update schedules by
group name.

Scheduler mutation and execution-role passing belong to Deployment only.
`UpdateSchedule` can change targets, inputs and execution roles as well as timing
and enabled state, so activated Diagnostics has Scheduler inspection only. It
cannot pause, resume or edit these jobs directly. Braintrust manages schedule
changes through the deployment workflow using supported module settings.
The module must restrict execution-role trust to the source account and schedule
group, and grant invocation only for its intended Lambda targets. The existing
runtime boundary limits those roles; it grants no permissions by itself.

Deployment and both human roles can read IAM policy and instance-profile tags
under the managed prefix.
The module's IAM ownership tag is metadata, not a new authorization boundary.

### CloudWatch metric sharing

The reference [Deployment services policy](deployment-services-policy.json)
includes OAM source-link permissions for one designated Braintrust receiver
account. Every bootstrap pins that receiver when it is issued, and issuance
fails without one. The generated package supplies its final values.

- Creation and updates require permission on both the customer source link
  and the pinned receiver sink, in the data-plane Region. New links can target
  only that receiver.
- Link creation and updates permit only `AWS::CloudWatch::Metric`. There is no
  log/trace sharing or sink-administration grant.
- Updates, tagging and deletion cover source links in the registered account
  and Region. An update cannot change the receiver. This scope assumes the
  account is dedicated to Braintrust workloads.
- Namespace filters belong to the monitoring module. IAM restricts the shared
  resource type, not individual metric namespaces or filter contents.
- One Terraform owner must manage each account/Region link, even when several
  data planes share it. Receiver setup and admission are separate from the
  customer source-link permissions.

Observer and activated Diagnostics can inspect source links without managing
them. Workload roles gain no Scheduler or OAM administration from these policies.

## Naming and scope

Activated Diagnostics can tune ECS Application Auto Scaling targets throughout
the registered account and Region, including targets under other bootstrap
prefixes. This grant is limited to the ECS desired task count; it does not check
target ownership. Direct ECS service updates remain prefix-scoped. The account
must be dedicated to Braintrust workloads; bootstrap prefixes do not provide
complete isolation between data planes.

Reserve one non-overlapping prefix per bootstrap, ending in a hyphen, such as
`bt-a-`. Every managed `deployment_name` must begin with it; the module limits
that name to 18 characters. One bootstrap may cover multiple data planes.

| Resource | Required naming |
| --- | --- |
| Management roles, under IAM path `/braintrust-byoc/` | `Braintrust{Deployment,Observer,Diagnostics}Role-<BOOTSTRAP_NAME>` |
| Runtime boundary, under the same path | `BraintrustRuntimeBoundary-<BOOTSTRAP_NAME>` |
| Human permissions policies, under the same path | `Braintrust{Inspection,InspectionServices,Diagnostics}Policy-<BOOTSTRAP_NAME>` |
| Other bootstrap managed policies | Same path; names ending in `-<BOOTSTRAP_NAME>` |
| Runtime roles, policies, and instance profiles | Root path `/`; names beginning with `<MANAGED_RESOURCE_PREFIX>` |

The IAM path is part of the ARN, not the role name. Bootstrap bucket names must
be outside the runtime prefix. Inline policies inherit their parent role.

Created runtime roles require the exact boundary. Deployment can manage
prefixed role policies and trust. Bootstrap IAM is protected except for the
exact Diagnostics trust update described below.
`PassRole` is constrained by resource and service; RDS receives its monitoring
role through `rds.amazonaws.com`, while that role trusts
`monitoring.rds.amazonaws.com`. Listed service-linked roles use AWS-managed
permissions and are not constrained by the runtime boundary or SCP.

Key creation and administration require
`BraintrustDeploymentName = deployment_name` within the managed prefix.
Do not override or remove this ownership tag. These references cover
module-created data-plane keys, not externally supplied keys.

Examples target the `aws` partition and one Region. Some infrastructure grants
are account-wide; the prefix is not complete isolation between data planes.
Brainstore operational permissions use module names and deployment tags.
The existing EventBridge rule controls cover the module's three named jobs;
Scheduler permissions separately cover schedule names under the managed prefix.

## Inputs

| Placeholder | Meaning |
| --- | --- |
| `<AWS_PARTITION>` | `aws`; other partitions need compatibility validation |
| `<AWS_ACCOUNT_ID>`, `<AWS_REGION>` | Dedicated account and data-plane Region |
| `<BOOTSTRAP_NAME>` | Generated bootstrap identifier, not the customer's display name; 1–16 lowercase letters, digits, or hyphens, starting with a letter or digit |
| `<MANAGED_RESOURCE_PREFIX>` | 2–8 lowercase letters, digits, or hyphens; start with a letter or digit and end in a hyphen |
| `<RUNTIME_BOUNDARY_ARN>` | Exact runtime boundary ARN from the naming table |
| `<DIAGNOSTICS_ROLE_ARN>` | Exact Diagnostics role from this bootstrap |
| `<BOOTSTRAP_STACK_ARN>` | Actual owning CloudFormation stack ARN (`AWS::StackId`), independent of the stack's name |
| `<STATE_BUCKET_NAME>`, `<OPERATION_LOG_BUCKET_NAME>` | Distinct customer-owned S3 buckets, outside the runtime prefix |
| `<BRAINTRUST_ARTIFACT_BUCKET_NAME>` | Exact Braintrust software bucket for the Region |
| License secret path | `braintrust-byoc/licenses/` in this account and Region; use a meaningful secret name beneath this shared path |
| `<BRAINTRUST_METRIC_RECEIVER_ACCOUNT_ID>` | Exact Braintrust receiver account, different from the source account; every bootstrap requires one |

[Trust inputs](../trust-policies/README.md) identify the Braintrust principals
and External ID. All final identifiers must be exact; never substitute `*`
for an unused value.

Bootstrap state and operation buckets use versioning and SSE-S3 encryption.
No separate bootstrap KMS key is required or supported by this contract.
Each data plane selects its own exact license secret ARN under
`braintrust-byoc/licenses/`. Create these secrets with default
AWS-managed `aws/secretsmanager` encryption. Deployment can describe and read
secrets under that path, but has no grant to create, modify, or delete them.
A second data plane or a changed license within the path does not require a
bootstrap change. This path grants no direct license access to Observer,
Diagnostics, or workload roles. New bootstrap Deployment roles in this account and Region share this permission
scope. Secret names do not isolate licenses between bootstraps or data planes.

Earlier issued bootstraps retain their exact-secret permissions. Applying a
new data-plane module or publishing this reference does not upgrade them.
The module creates a separate data-plane key.

State access is limited to the bootstrap root and per-deployment backend keys.
Only `*.tflock` objects have a direct delete grant. Operation records have
`PutObject`, not an object-read grant. Versioning preserves prior versions;
writes can still replace the current version. Additional Object Lock retention
is a customer control, not a guarantee of this package.

## Diagnostics constraints

Diagnostics keeps all three permission policies attached. Its inactive trust blocks
assumption; activation changes only the exact role's trust to allow the designated source
role, named engineers, and an absolute deadline. Deployment cannot change
Diagnostics permissions or attachments. Readback uses its existing `iam:GetRole`
metadata permission.

The trust-update Allow requires the session tag
`outpost_diagnostics_capability` to be `diagnostics_grant` or `diagnostics_close`.
The deployment service derives this tag from the authorized operation; ordinary
Terraform sessions do not receive it. This is a service-issued capability, not
independent customer approval. The customer-disable inline deny overrides it.

`iam:UpdateAssumeRolePolicy` replaces the trust document. IAM limits the target
role, not the policy contents. The activation workflow must preserve the exact
principal, verified UserIds, and deadline. Customer trust binds both requested
SourceIdentity and role-session name to the inherited `aws:SourceIdentity`,
which Braintrust verifies against signed AAM UserId at source-role entry. See the
[trust examples](../trust-policies/README.md#diagnostics-trust-states).

Deployment is explicitly denied updates, deletion, change-set creation/execution,
and stack-policy changes on the exact owning bootstrap stack. It cannot directly
remove the disable policy or change the fixed Diagnostics grants. This does not
prove isolation from another privileged stack service role or Lambda; those
delegated paths and reserved resource ownership require separate review.

Session Manager entry requires the logged document and both deployment and
Brainstore role tags. ECS Exec targets the managed prefix. Session transport
uses `ssmmessages:OpenDataChannel` with `Resource: "*"`; target authorization
remains on `StartSession` and `ExecuteCommand`.

Deployment has no automated session-termination grant. Trust expiry blocks new
assumptions; issued credentials and connections follow their own timeouts.
Diagnostics retains its existing own-session controls.
See [Diagnostics](../diagnostics.md) for activation, expiry, and revocation.

## External feature requirements

The base boundary permits the API handler to assume only prefixed internal
`QuarantineInvokeRole` and `AIProxyInvokeRole` targets. Module-generated target
trust identifies that data plane's API handler.

The Gateway boundary permits `sts:AssumeRole` from this bootstrap's prefixed
`*-gateway-task` roles with the module's `bt:*` External ID convention. This is
the ECS task role, not its `*-gateway-task-exec` execution role. Destination
roles are intentionally not enumerated in the shared boundary: configure exact
Bedrock role ARNs using `ai_gateway_bedrock_assume_role_arns`. The resulting
workload policy and each destination role's trust restrict access. The destination
role grants the required Bedrock permissions. A boundary allowance alone does
not grant access, and this flow does not require direct Bedrock permissions on
the Gateway task role.

The module's empty feature allowlist can produce `Resource: "*"`; configure
explicit destinations before enabling the feature. Other integrations, including
S3 export, still need their own workload policy, matching boundary allowance,
and destination trust. The Gateway allowance does not authorize other workloads.

Direct S3, KMS, and other service calls have no universal ownership perimeter in
this package. Scope each integration's source and destination policies and
monitor activity in the destination account too.

## Additional permissions and validation

The EKS policy permits scoped AWS management and the bounded Sandbox access
entries described above. The module's installer configures workloads and
Kubernetes RBAC. These grants do not add interactive Kubernetes access to
Observer or Diagnostics.

The optional `./validate.sh` checks these policy references. A supplied directory
must preserve this layout and statement IDs with final values; it is not the
CloudFormation handoff. Managed-policy size checks omit optional statement IDs,
matching the generated package.
`VALIDATE_WITH_AWS=1` additionally uses IAM Access Analyzer.
These checks verify syntax, sizes, and static constraints, not live behavior.
Actual deployment, role assumption, allowed/denied access, logging, and trust closure
require separate acceptance.
