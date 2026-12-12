mock_provider "aws" {
  mock_data "aws_eks_addon_version" {
    defaults = { version = "v1.2.3-eksbuild.1" }
  }

  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }

  mock_data "aws_ec2_instance_type" {
    defaults = {
      supported_architectures    = ["arm64"]
      default_vcpus              = 32
      memory_size                = 131072
      instance_storage_supported = true
      instance_disks             = [{ size = 950, count = 2, type = "ssd" }]
    }
  }
  mock_data "aws_subnet" {
    defaults = {
      vpc_id                  = "vpc-123"
      map_public_ip_on_launch = false
    }
  }
}

override_data {
  target = data.aws_subnet.private["0"]
  values = { availability_zone = "us-east-1a", vpc_id = "vpc-123", map_public_ip_on_launch = false }
}

override_data {
  target = data.aws_subnet.private["1"]
  values = { availability_zone = "us-east-1b", vpc_id = "vpc-123", map_public_ip_on_launch = false }
}

override_data {
  target = data.aws_subnet.private["2"]
  values = { availability_zone = "us-east-1c", vpc_id = "vpc-123", map_public_ip_on_launch = false }
}

variables {
  deployment_name            = "bt-test"
  vpc_id                     = "vpc-123"
  private_subnet_ids         = ["subnet-1", "subnet-2", "subnet-3"]
  kms_key_arn                = "arn:aws:kms:us-east-1:123456789012:key/test-key"
  custom_tags                = {}
  kubernetes_version         = "1.37"
  admin_role_arn             = "arn:aws:iam::123456789012:role/deploy"
  authorized_security_groups = { "Terraform runner" = "sg-123" }
  node_groups = {
    services   = { instance_type = "m8g.4xlarge", node_count = 3, root_disk_size_gib = 100 }
    brainstore = { instance_type = "m8gd.8xlarge", node_count = 6, root_disk_size_gib = 50, ephemeral_storage_gib = 1400 }
  }
}

run "brainstore_uses_private_nvme_pool" {
  command = plan

  module {
    source = "./modules/eks-cluster"
  }

  assert {
    condition = (
      strcontains(base64decode(aws_launch_template.nodes["brainstore"].user_data), "strategy: RAID0") &&
      aws_launch_template.nodes["services"].user_data == null &&
      aws_launch_template.nodes["brainstore"].block_device_mappings[0].ebs[0].encrypted
    )
    error_message = "Only the Brainstore pool should bootstrap NVMe for kubelet, while its root EBS volume is encrypted."
  }

  assert {
    condition = (
      aws_eks_node_group.nodes["brainstore"].labels["braintrust/workload"] == one(aws_eks_node_group.nodes["brainstore"].taint).value &&
      aws_eks_node_group.nodes["brainstore"].scaling_config[0].desired_size == 6 &&
      aws_eks_node_group.nodes["services"].labels["braintrust/workload"] == "services" &&
      aws_eks_cluster.data_plane.vpc_config[0].endpoint_private_access &&
      !aws_eks_cluster.data_plane.vpc_config[0].endpoint_public_access &&
      aws_vpc_security_group_ingress_rule.private_api["Terraform runner"].from_port == 443
    )
    error_message = "Brainstore must be tainted and isolated from services, and the Kubernetes API must be private by default."
  }
}

run "rejects_root_disk_only_brainstore" {
  command = plan

  module {
    source = "./modules/eks-cluster"
  }

  override_data {
    target = data.aws_ec2_instance_type.nodes["brainstore"]
    values = {
      supported_architectures    = ["arm64"]
      default_vcpus              = 32
      memory_size                = 131072
      instance_storage_supported = false
      instance_disks             = []
    }
  }

  expect_failures = [data.aws_ec2_instance_type.nodes["brainstore"]]
}

run "rejects_insufficient_nvme_headroom" {
  command = plan

  module {
    source = "./modules/eks-cluster"
  }

  override_data {
    target = data.aws_ec2_instance_type.nodes["brainstore"]
    values = {
      supported_architectures    = ["arm64"]
      default_vcpus              = 32
      memory_size                = 131072
      instance_storage_supported = true
      instance_disks             = [{ size = 950, count = 1, type = "ssd" }]
    }
  }

  expect_failures = [data.aws_ec2_instance_type.nodes["brainstore"]]
}
