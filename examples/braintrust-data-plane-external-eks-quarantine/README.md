# Braintrust Data Plane - External EKS with Quarantine VPC

This is an example configuration for deploying a Braintrust data plane with the following characteristics:

- **External EKS Deployment Mode**: Uses `use_deployment_mode_external_eks = true` to deploy services on an existing EKS cluster managed outside of Terraform
- **EKS Pod Identity**: Enables `enable_eks_pod_identity = true` for the Braintrust IAM roles
- **Quarantine VPC**: Deploys the Quarantine VPC (`enable_quarantine_vpc = true`) for running user-defined functions in an isolated environment

## Quarantine VPC IAM Permissions

The Quarantine VPC IAM permissions are automatically deployed when `enable_quarantine_vpc = true`, even when using `use_deployment_mode_external_eks = true`. These IAM resources are created in the `services-common` module:

- `QuarantineFunctionRole` - Role used by the quarantined Lambda functions  
- `APIHandlerQuarantinePolicy` - Policy attached to the API handler role for quarantine operations

These resources are available for use by your EKS-deployed services via EKS Pod Identity.

## Configuration

### Required Settings

1. **EKS Configuration**:
   - Set `use_deployment_mode_external_eks = true`
   - Set `enable_eks_pod_identity = true`, or `enable_eks_irsa = true` with `existing_eks_cluster_arn`. The API role has no other trust on external EKS, so the plan fails without one of them (or `override_api_iam_role_trust_policy`).
   - IRSA reads the cluster's OIDC issuer at plan time, so the EKS cluster has to exist before the first plan. If you use IRSA, create the cluster first (step 4 below) and set `enable_eks_irsa = true` and `existing_eks_cluster_arn` on the first apply.

2. **Quarantine VPC**:
   - Set `enable_quarantine_vpc = true` (this is the default)
   - Optionally customize `quarantine_vpc_cidr` if needed

### Setup Steps

1. **Configure Terraform**:
   - Modify `provider.tf` to use your AWS account and region
   - Modify `terraform.tf` to use your remote backend (S3, etc.)
   - Update `main.tf` with your organization name and any custom settings

2. **Initialize your AWS account**:
   - If using a brand new AWS account, run `./scripts/create-service-linked-roles.sh` once

3. **Deploy the infrastructure** (initial deployment):
   ```bash
   terraform init
   terraform plan
   terraform apply
   ```

   **Note** - As shipped, `main.tf` sets `enable_eks_pod_identity = true`, so this first apply creates the API and Brainstore roles trusting `pods.eks.amazonaws.com` with no cluster or namespace condition. Step 5a limits that trust once the cluster exists.

4. **Create your EKS cluster** (outside of this Terraform module):
   - Deploy your EKS cluster in your AWS account
   - Enable the EKS Pod Identity Agent and create the Helm release namespace
   - Note the EKS cluster ARN, namespace, and security group ID
   - Generate a kubeconfig for this cluster. Terraform uses this file to connect to Kubernetes during setup and cleanup.

     ```bash
     aws eks update-kubeconfig --name <cluster-name> --region <cluster-region> --kubeconfig ~/.kube/braintrust-eks
     ```

5. **Configure post-EKS settings** (after EKS cluster exists):

   After your EKS cluster is created, update `main.tf` with the following configurations and re-apply:

   a. **Configure the cluster and namespace**:

      Set these in your Terraform variables file. Braintrust workloads use the same namespace. The namespace defaults to `braintrust` once the cluster ARN is set.

      ```hcl
      existing_eks_cluster_arn = "<your EKS cluster ARN>"
      eks_namespace            = "<your EKS namespace>"
      eks_kubeconfig_path      = "~/.kube/braintrust-eks"
      ```

   b. **Configure database and Redis security groups**:

      ```hcl
      database_authorized_security_groups = {
        "<your EKS cluster security group name>" = "<your EKS cluster security group ID>"
      }
      redis_authorized_security_groups = {
        "<your EKS cluster security group name>" = "<your EKS cluster security group ID>"
      }
      ```

   c. **Re-apply Terraform**:

      This apply creates the Gateway signing key, Pod Identity association, and signing Secret in the Helm release namespace. Run it with AWS CLI credentials that can connect to the cluster and write Secrets in that namespace.

      ```bash
      terraform plan
      terraform apply
      ```

6. **Deploy Braintrust services to EKS**:
   - Set up EKS Pod Identity associations for the API and Brainstore IAM roles
   - Deploy Braintrust with Helm in the configured namespace. The Gateway uses the signing resources from Terraform with its default service account.
   - Ensure services can access the Quarantine VPC

## Removing the EKS integration

Uninstall the Helm release before removing its signing resources. Keep the cluster
and its kubeconfig available while applying with `existing_eks_cluster_arn` cleared,
or while destroying the stack. After Terraform removes `braintrust-gateway-usage`,
you can remove the kubeconfig and cluster.

## Outputs

After deployment, you can get important values using:

```bash
terraform output
```

Key outputs:

**Quarantine VPC Resources:**

- `quarantine_vpc_id` - The Quarantine VPC ID for configuring your EKS services
- `quarantine_function_role_arn` - IAM role ARN used by quarantined Lambda functions
- `quarantine_private_subnet_1_id` - First private subnet ID in the quarantine VPC
- `quarantine_private_subnet_2_id` - Second private subnet ID in the quarantine VPC
- `quarantine_private_subnet_3_id` - Third private subnet ID in the quarantine VPC
- `quarantine_vpc_default_security_group_id` - Default security group ID for the quarantine VPC

**Other Resources:**

- `main_vpc_id` - The main VPC ID

## Network Configuration

⚠️ **WARNING**: Choose your VPC CIDR blocks carefully. Changing them after deployment requires a complete rebuild.

- Main VPC CIDR: Default is `10.175.0.0/21`
- Quarantine VPC CIDR: Default is `10.175.8.0/21`

Ensure these don't conflict with:
- Other VPCs you plan to peer with Braintrust
- Your EKS cluster's VPC
- Any other network resources in your AWS account

## Additional Resources

- See the main [README.md](../../README.md) for general information
- See [examples/braintrust-data-plane/README.md](../braintrust-data-plane/README.md) for standard deployment examples
