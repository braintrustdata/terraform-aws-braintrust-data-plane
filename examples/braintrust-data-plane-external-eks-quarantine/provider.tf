provider "aws" {
  region = "us-east-1" # Change this to your AWS region

  # Optional, but recommended. Use a specific AWS credential profile for creating the Braintrust
  # resources. This helps prevent accidental changes in the wrong account.
  # Uncomment and set one of your profiles: default, sandbox, or 982534393296_AdministratorAccess
  # profile = "default"

  # Optional, but recommended. Only allow running in a specific AWS account.
  # This is helpful for preventing accidental changes in the wrong account.
  # allowed_account_ids = ["<your AWS account ID>"]

  # Optionally, you can add default tags to all resources created by this module.
  # default_tags {
  #   tags = {
  #     YourCustomTag = "<your-custom-value>"
  #   }
  # }
}

provider "kubernetes" {
  alias                  = "gateway_signing"
  host                   = one(data.aws_eks_cluster.gateway_signing[*].endpoint)
  cluster_ca_certificate = var.existing_eks_cluster_arn == null ? null : base64decode(data.aws_eks_cluster.gateway_signing[0].certificate_authority[0].data)

  dynamic "exec" {
    for_each = data.aws_eks_cluster.gateway_signing
    content {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", exec.value.name, "--region", local.eks_cluster_region]
    }
  }
}
