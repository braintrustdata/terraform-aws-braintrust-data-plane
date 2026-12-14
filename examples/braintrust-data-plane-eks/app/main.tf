data "terraform_remote_state" "infra" {
  backend = "local"
  config = {
    path = "${path.module}/../infra/terraform.tfstate"
  }
}

locals {
  infrastructure = data.terraform_remote_state.infra.outputs.eks_application
  eks_token_args = ["eks", "get-token", "--cluster-name", local.infrastructure.cluster_name, "--region", local.infrastructure.region]
}

provider "aws" {
  region = local.infrastructure.region
}

data "aws_eks_cluster" "data_plane" {
  name = local.infrastructure.cluster_name
}

provider "kubernetes" {
  host                   = data.aws_eks_cluster.data_plane.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.data_plane.certificate_authority[0].data)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = local.eks_token_args
  }
}

provider "helm" {
  kubernetes = {
    host                   = data.aws_eks_cluster.data_plane.endpoint
    cluster_ca_certificate = base64decode(data.aws_eks_cluster.data_plane.certificate_authority[0].data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = local.eks_token_args
    }
  }
}

module "eks-app" {
  source = "../../../modules/eks-app"

  infrastructure                = local.infrastructure
  brainstore_license_secret_arn = var.brainstore_license_secret_arn
  ingress = {
    domain_name     = var.domain_name
    certificate_arn = var.certificate_arn
    route53_zone_id = var.route53_zone_id
    source_cidrs    = var.source_cidrs
  }
}

output "api_url" {
  value = module.eks-app.api_url
}
