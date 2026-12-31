# Sandbox Service

This module deploys a dedicated private EKS cluster for Firecracker workers in
the main data-plane VPC. It requires three dedicated private subnets in distinct
availability zones. The root VPC module creates these subnets for a managed VPC;
callers using an existing VPC supply their own dedicated subnets. Application
subnets are rejected. The caller manages routes and VPC DNS settings in an existing VPC.
The root enables ACL management for supplied subnets by default. Set
`sandbox_service_manage_existing_subnet_network_acl = false` at the root to
keep an external ACL. See [ACL ownership and teardown](../../README.md#sandbox-service-network-acls).

Terraform owns the cluster, system node group, launch templates, security groups,
IAM roles, Pod Identity associations, private DNS zone, installer Lambdas, TLS
secret containers and a private Secrets Manager endpoint. Deployment storage creates
the filesystem checkpoint bucket with this fleet, unless the root supplies
`existing_sandbox_filesystems_bucket_arn`. A supplied bucket is not deleted
with the fleet. Workers use local
NVMe storage and nested virtualization. System nodes
run cluster DNS, the worker controller and autoscaler. Node CNI permissions allow
ENI creation only in the three dedicated subnets.

Terraform owns the worker node group. The installer in `installer/` mirrors the
GKE module's bootstrap: the module ships it as `installer/installer.zip`, built by
`scripts/build-sandbox-installer`, and `aws_lambda_invocation` runs it
on create, update and destroy. A TLS function creates persistent CAs and mTLS
bundles in Secrets Manager. The Lambda runtime has no `openssl`, so it loads the
`cryptography` and `cffi` wheels pinned in `installer/VERSIONS.json`. A separate
in-VPC release function writes the Kubernetes Secrets and runs Helm with the
pinned binary. Installer source changes re-run both functions.

First installs and worker node group replacements wait for workers to become
ready, including retries while the old group drains. When the current group has
a completed rollout, same-group upgrades return after applying the chart.
Check the `sandbox-rollout` ConfigMap for the completed revision.

`VERSIONS.json` pins one Braintrust release for the worker image, guest image
and chart, like the other modules. Terraform reads no release metadata. Helm
installs the chart from `oci://public.ecr.aws/braintrust/helm/sandbox-service`
at `X.Y.Z` for release `vX.Y.Z`. The installer
reads the existing deployment license by ARN and version and writes a
Kubernetes Secret for worker telemetry. Terraform passes only the
secret ARN and version to the installer; Helm values reference the Kubernetes Secret.
The VPC-local installer reaches the private EKS
endpoint without requiring Kubernetes access from the Terraform runner. TLS
private keys are generated in Secrets Manager and never read into Terraform
state. An endpoint-specific Secrets Manager URL avoids changing VPC private DNS.

Inbound worker rules allow the controller and `authorized_security_groups` on
TCP 9400. Authorized callers can reach the Kubernetes API on TCP 443; Loop's
task role receives only the chart's worker-node-reader Kubernetes group.
Workers reach cluster DNS and the Kubernetes API through explicit security-group
references. Public IPv4 prefix lists exclude private, shared, loopback and
link-local addresses. This module owns a private NLB for Loop's forward proxy
on TCP 4002. The root authorizes that NLB to reach Loop; the Loop module owns its
inbound rule. This path uses no Lambda sandbox resources.

Managed subnets have a separate ACL allowing cluster traffic, runtime access,
proxy access and public HTTPS. Return ports 32768–65535 are permitted for
runtime connections, and 1024–65535 for public HTTPS replies to the release Lambda
and nodes. A caller-provided subnet policy must
permit those paths. Security groups and guest network policy remain necessary;
the return-port allowances are stateless, and AWS subnet ACLs do not filter
Amazon-provided DNS or instance metadata. Use dedicated subnet ranges with
enough free addresses for worker nodes and CNI allocations.

Existing VPCs must provide DNS support and outbound connectivity to image
registries, including the chart's `public.ecr.aws`, AWS APIs and `get.helm.sh`
for the release function. The TLS function runs outside the VPC
and downloads its pinned wheels from `files.pythonhosted.org`. If caller-managed private AWS API
endpoints override public DNS, authorize their required traffic in both the
endpoint and node security groups and the subnet ACLs. The root exposes worker
and system security group IDs for those caller-owned rules. Worker types must be
available in the selected region and availability zones. This deployment adds EKS, EC2 and
single-subnet Secrets Manager endpoint charges. The release installer and that
endpoint use the first sandbox subnet; an outage of its Availability Zone only
delays applies that run the installer.

Subnet, instance-type, launch-template and Kubernetes-version changes replace
the worker pool. Terraform creates the new pool and the release installer points
the chart at it. The worker controller then drains the old pool's workers, up to
10 minutes each and concurrently, and Terraform deletes the old pool once the
installer returns. Sandboxes still running when a drain times out stop, and
restart from their last filesystem checkpoint without process state. Draining,
node scale-up and worker startup usually fit the installer's 13-minute wait. When
they don't, the apply fails with the old pool still running, and running it again
resumes the wait. Launch-template and Kubernetes-version changes also replace the
single system node; the controller, external-dns and node autoscaler move to the
new node when the old one is deleted. Image-only changes update the chart without
touching nodes.
Changing `brainstore_license_key_secret_version` rewrites the worker telemetry
Secret and changes the worker pod template. Workers read the license at startup,
so the worker controller drains and replaces every worker, as for an image
change.
The node autoscaler finds its node groups through the
`k8s.io/cluster-autoscaler/enabled` and `k8s.io/cluster-autoscaler/<cluster>`
tags that EKS puts on every managed node group's Auto Scaling group. It adds a
worker when a worker pod can't be scheduled. The system group stays at one node.
Autoscaler scale-in does not honor the worker PodDisruptionBudget and stops a
worker after 15 minutes.

Filesystem retention uses a dedicated encrypted private S3 bucket and a worker
Pod Identity scoped to its checkpoint prefix. Workers receive no API or
Brainstore bucket permissions. Checkpoints restore the last completed filesystem
state; they do not transfer Lambda files or preserve running process memory.

For a module-created bucket, `sandbox_checkpoint_retention_days` expires checkpoint
objects after 14 days by default and keeps shared base-image chunks. Turning off
`create_sandbox_service` or Loop deletes the bucket. S3 blocks that deletion until
the bucket is empty.

For a bucket supplied through `existing_sandbox_filesystems_bucket_arn`, the caller
owns the bucket and must configure retention. The module leaves the bucket and
its lifecycle rules in place when the fleet is removed.

The root's `create_sandbox_service` deploys this module, `enable_sandbox_service`
switches Loop's backend to it, and `create_loop_runtime_microvm = false` removes
the Lambda sandbox infrastructure; see the root README for both rollouts. Every
chat starts a fresh Sandbox Service sandbox; existing Lambda files and processes
are discarded. Enabling configures Loop's service image, mTLS files, private
discovery and private egress URL. TLS
uses native ECS secret injection into an initialization container; the Loop task
role has no Secrets Manager access. Selecting a different backend creates fresh
sandbox environments without recovering prior files or processes.

Disabling the service runs the installer's delete step before Terraform removes
the pool or cluster. The installer sets the chart's worker replicas to zero to
request a drain, waits for the worker controller, then uninstalls the chart. The
chart's `check-drained` pre-delete hook refuses while workers remain occupied.
In that case the apply fails before anything is deleted; inspect the
`sandbox-rollout` ConfigMap and retry once the drain completes. The private DNS zone is deleted with its records, including
any external-dns entries the chart did not remove. Keep node roles, network rules and checkpoint
storage available until draining and any required recovery are complete.
