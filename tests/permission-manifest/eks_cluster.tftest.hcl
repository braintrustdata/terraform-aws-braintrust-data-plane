mock_provider "aws" {
  mock_data "aws_eks_addon_version" {
    defaults = { version = "v1.2.3-eksbuild.1" }
  }

  mock_data "aws_partition" {
    defaults = { partition = "aws-manifest", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_ec2_instance_type" {
    defaults = {
      supported_architectures    = ["arm64"]
      default_vcpus              = 32
      memory_size                = 131072
      instance_storage_supported = true
      instance_disks             = [{ size = 1900, count = 1, type = "ssd" }]
    }
  }
  mock_resource "aws_eks_cluster" {
    defaults = { vpc_config = { cluster_security_group_id = "sg-0123456789abcdef0" } }
  }
  mock_resource "aws_eks_node_group" {
    defaults = { resources = [{ autoscaling_groups = [{ name = "eks-bt-manifest-services-0000" }] }] }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
}

run "eks_cluster_and_node_roles" {
  command = apply
  module { source = "./modules/eks-cluster" }

  variables {
    deployment_name            = "bt-manifest"
    vpc_id                     = "vpc-0123456789abcdef0"
    private_subnet_ids         = ["subnet-00000000000000001", "subnet-00000000000000002", "subnet-00000000000000003"]
    kms_key_arn                = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000001"
    admin_role_arn             = "arn:aws-manifest:iam::123456789012:role/customer-admin"
    public_endpoint_cidrs      = ["192.0.2.1/32"]
    authorized_security_groups = { "Terraform runner" = "sg-0123456789abcdef1" }
    custom_tags                = {}
    kubernetes_version         = "1.37"
    node_groups = {
      services   = { instance_type = "m8g.4xlarge", node_count = 3, root_disk_size_gib = 100 }
      brainstore = { instance_type = "m8gd.8xlarge", node_count = 6, root_disk_size_gib = 50, ephemeral_storage_gib = 1400 }
    }
  }

  override_data {
    target = data.aws_subnet.private["0"]
    values = { vpc_id = "vpc-0123456789abcdef0", availability_zone = "us-east-1a" }
  }
  override_data {
    target = data.aws_subnet.private["1"]
    values = { vpc_id = "vpc-0123456789abcdef0", availability_zone = "us-east-1b" }
  }
  override_data {
    target = data.aws_subnet.private["2"]
    values = { vpc_id = "vpc-0123456789abcdef0", availability_zone = "us-east-1c" }
  }

  override_resource {
    target = aws_iam_role.cluster
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-eks_cluster.cluster"
      id  = "manifest-eks_cluster.cluster"
    }
  }
  override_resource {
    target = aws_iam_role.nodes
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-eks_cluster.nodes"
      id  = "manifest-eks_cluster.nodes"
    }
  }
}
