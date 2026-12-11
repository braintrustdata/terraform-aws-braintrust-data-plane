# Braintrust data plane on EKS

Use this example for a new AWS deployment. The `infra` root owns the EKS cluster,
node groups, Pod Identity associations, RDS, ElastiCache, S3, and the VPC. The
`app` root installs the Braintrust Helm chart, configures its secrets, and
provisions an HTTPS ALB with a Route 53 record. The ALB sends `/v1/proxy` and its
descendants to AI Gateway and other requests to the API. Helm runs database
migrations before rolling out Brainstore and the API.

The example uses relative module sources for this checkout. If you copy the
example, point both module sources at the same reviewed Terraform module
revision. The application module is in `modules/eks-app` in that revision.

## Create the infrastructure

1. Configure the AWS provider and state backend in `infra`. Run with
   a customer-authorized IAM identity that can provision the resources and grant
   the explicit Kubernetes administrator role. The managed BYOC bootstrap role
   for Sandbox Service does not grant this Kubernetes administrator access.
2. Set `region`, `deployment_name`, `braintrust_org_name`, and
   `kubernetes_admin_role_arn`. For a runner in the VPC, pass its security group
   in `kubernetes_api_authorized_security_groups`. To run Helm from outside the
   VPC, set `kubernetes_api_public_cidrs` to the runner's egress CIDRs.
3. Run `terraform init` and `terraform apply` in `infra`.

Existing VPCs use the usual `create_vpc = false` and numbered subnet inputs.
EKS uses three private subnets in different availability zones. The subnets
need access to AWS APIs and the public Braintrust image registry. In a VPC with
a customer-managed deployment key, grant the standard Auto Scaling service-linked
role access to encrypt and launch the worker root volumes.

Check EC2 On-Demand Standard vCPU quota `L-1216C47A` and instance availability in
all three zones. The default groups use 240 vCPUs before an EKS rolling update
surges capacity. Allow additional capacity for the update.

## Install the application

1. Configure the app state backend and `data.terraform_remote_state.infra` to
   read the infrastructure stack. The example uses local state for both roots.
   In production, restrict and encrypt both state backends. The app state
   contains the Kubernetes secret values.
2. Run Terraform with the Kubernetes administrator role from the first root and
   a network path to the EKS API. Set `brainstore_license_secret_arn` to the
   Secrets Manager ARN containing the Brainstore license as a plain string.
   Set `domain_name`, `certificate_arn`, `route53_zone_id`, and `source_cidrs`.
   Use a certificate in the ALB's region and a DNS zone reachable by clients.
3. Run `terraform init` and `terraform apply` in `app`. Register the resulting
   `api_url` with Braintrust. Verify the ALB targets are healthy and all five
   Brainstore pods are ready on distinct nodes.

The example uses an internal ALB. For public ingress, set `internal = false`
and supply at least two public subnets in distinct availability zones in the
same VPC in the app module's `ingress` input.

To enable Lambda quarantine, provide a `quarantine_proxy_url` reachable from
the Quarantine VPC, including the `/v1/proxy` path, or pair public ingress with
`enable_quarantine_vpc = true`. The app module configures the quarantine role,
subnets, and security group on the API pods. Keep the required quarantine
egress addresses in the public ALB's `source_cidrs`.

## Size or update Brainstore

The default pool uses six `m8gd.8xlarge` ARM64 nodes for two readers, two fast
readers, one writer, and one spare for rolling updates. Increase
`eks_cluster.brainstore.node_count` before increasing the replica counts. Keep
at least one spare node. You can allocate a replica for the automation writer
in the same configuration.

Brainstore is the only application workload admitted to this pool. AL2023
`nodeadm` configures the instance-store SSDs with RAID0 for Kubernetes
ephemeral storage. Each Brainstore pod reserves 1,400 GiB and uses at most
1,190 GiB for the cache volume. EC2 root disks are encrypted gp3. Durable
Brainstore data stays in S3 and RDS. Replacing a node discards its local cache.
A single writer may pause during node maintenance.

Run `kubectl get nodes -l braintrust/workload=brainstore` to list the Brainstore
nodes. Check each node's allocatable `ephemeral-storage` with `kubectl describe
node` and confirm it exceeds the configured request. The node type must provide
at least 20% disk headroom over the pod budget.

Apply `infra` before `app` for upgrades. Destroy `app` before destroying
`infra` so Terraform can reach Kubernetes to remove its resources. The
example does not migrate an existing ECS deployment or configure Loop Runtime.
AWS Loop Runtime uses ECS and its separate Sandbox Service configuration.
