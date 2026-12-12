provider "aws" {
  region = var.region
}

module "braintrust-data-plane" {
  source = "../../.."

  deployment_name                  = var.deployment_name
  braintrust_org_name              = var.braintrust_org_name
  use_deployment_mode_external_eks = true
  eks_cluster = {
    admin_role_arn                 = var.kubernetes_admin_role_arn
    public_endpoint_cidrs          = var.kubernetes_api_public_cidrs
    api_authorized_security_groups = var.kubernetes_api_authorized_security_groups
  }

  enable_loop_runtime                    = var.enable_loop_runtime
  existing_brainstore_license_key_secret = var.existing_brainstore_license_key_secret

  # Enable quarantine with a proxy URL reachable from the Quarantine VPC.
  enable_quarantine_vpc = var.quarantine_proxy_url != null
  quarantine_proxy_url  = var.quarantine_proxy_url
}

output "eks_application" {
  value = module.braintrust-data-plane.eks_application
}
