locals {
  cluster_name = "${var.deployment_name}-eks"
  common_tags  = merge(var.custom_tags, { BraintrustDeploymentName = var.deployment_name })
  iam_tags     = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })
  node_policies = toset([
    "AmazonEKSWorkerNodePolicy",
    "AmazonEKS_CNI_Policy",
    "AmazonEC2ContainerRegistryPullOnly",
  ])
}

data "aws_partition" "current" {}

data "aws_subnet" "private" {
  for_each = { for index, id in var.private_subnet_ids : tostring(index) => id }
  id       = each.value

  lifecycle {
    postcondition {
      condition     = self.vpc_id == var.vpc_id && !self.map_public_ip_on_launch
      error_message = "EKS nodes must use private subnets in the data plane VPC."
    }
  }
}

resource "aws_iam_role" "cluster" {
  name                 = "${local.cluster_name}-cluster"
  permissions_boundary = var.permissions_boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowEksAssumeRole"
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "eks.amazonaws.com" }
    }]
  })
  tags = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_iam_role" "nodes" {
  name                 = "${local.cluster_name}-nodes"
  permissions_boundary = var.permissions_boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowEc2AssumeRole"
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
  tags = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "nodes" {
  for_each   = local.node_policies
  role       = aws_iam_role.nodes.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/${each.key}"
}

resource "aws_cloudwatch_log_group" "cluster" {
  name              = "/aws/eks/${local.cluster_name}/cluster"
  retention_in_days = 30
  tags              = local.common_tags
}

resource "aws_eks_cluster" "data_plane" {
  name                      = local.cluster_name
  role_arn                  = aws_iam_role.cluster.arn
  version                   = var.kubernetes_version
  enabled_cluster_log_types = ["api", "audit", "authenticator"]
  tags                      = local.common_tags

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = false
  }

  vpc_config {
    subnet_ids              = [for subnet in data.aws_subnet.private : subnet.id]
    endpoint_private_access = true
    endpoint_public_access  = length(var.public_endpoint_cidrs) > 0
    public_access_cidrs     = length(var.public_endpoint_cidrs) > 0 ? var.public_endpoint_cidrs : null
  }

  encryption_config {
    provider {
      key_arn = var.kms_key_arn
    }
    resources = ["secrets"]
  }

  lifecycle {
    precondition {
      condition     = length(distinct([for subnet in data.aws_subnet.private : subnet.availability_zone])) == 3
      error_message = "EKS requires three private subnets in distinct availability zones."
    }
  }

  depends_on = [aws_cloudwatch_log_group.cluster, aws_iam_role_policy_attachment.cluster]
}

resource "aws_eks_access_entry" "admin" {
  cluster_name  = aws_eks_cluster.data_plane.name
  principal_arn = var.admin_role_arn
  type          = "STANDARD"
  tags          = local.common_tags
}

resource "aws_eks_access_policy_association" "admin" {
  cluster_name  = aws_eks_access_entry.admin.cluster_name
  principal_arn = aws_eks_access_entry.admin.principal_arn
  policy_arn    = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}

data "aws_ec2_instance_type" "nodes" {
  for_each      = var.node_groups
  instance_type = each.value.instance_type

  lifecycle {
    postcondition {
      condition     = contains(self.supported_architectures, "arm64")
      error_message = "EKS node groups must use Arm64 instance types."
    }

    postcondition {
      condition     = each.value.ephemeral_storage_gib != null || (self.default_vcpus >= 16 && self.memory_size >= 32 * 1024)
      error_message = "Service nodes need at least 16 vCPUs and 32 GiB RAM for API and Gateway capacity."
    }

    postcondition {
      condition = each.value.ephemeral_storage_gib == null ? true : (
        self.instance_storage_supported &&
        each.value.ephemeral_storage_gib <= floor(sum(concat([0], [
          for disk in self.instance_disks : disk.size * disk.count if lower(disk.type) == "ssd"
        ])) * 0.8 * pow(10, 9) / pow(2, 30)) &&
        self.default_vcpus >= 32 &&
        self.memory_size >= 120 * 1024
      )
      error_message = "Brainstore needs at least 32 vCPUs, 120 GiB RAM, and local NVMe instance storage with at least 20% free space above the configured pod budget."
    }
  }
}

resource "aws_launch_template" "nodes" {
  for_each    = var.node_groups
  name_prefix = "${local.cluster_name}-${each.key}-"
  tags        = local.common_tags

  vpc_security_group_ids = [aws_eks_cluster.data_plane.vpc_config[0].cluster_security_group_id]

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      volume_type           = "gp3"
      volume_size           = each.value.root_disk_size_gib
      delete_on_termination = true
    }
  }

  dynamic "tag_specifications" {
    for_each = toset(["instance", "volume"])
    content {
      resource_type = tag_specifications.value
      tags          = local.common_tags
    }
  }

  user_data = each.value.ephemeral_storage_gib == null ? null : base64encode(<<-EOT
    MIME-Version: 1.0
    Content-Type: multipart/mixed; boundary="NODECONFIG"

    --NODECONFIG
    Content-Type: application/node.eks.aws

    apiVersion: node.eks.aws/v1alpha1
    kind: NodeConfig
    spec:
      instance:
        localStorage:
          strategy: RAID0
    --NODECONFIG--
  EOT
  )
}

resource "aws_eks_node_group" "nodes" {
  for_each        = var.node_groups
  cluster_name    = aws_eks_cluster.data_plane.name
  node_group_name = each.key
  node_role_arn   = aws_iam_role.nodes.arn
  subnet_ids      = [for subnet in data.aws_subnet.private : subnet.id]
  version         = aws_eks_cluster.data_plane.version
  ami_type        = "AL2023_ARM_64_STANDARD"
  capacity_type   = "ON_DEMAND"
  instance_types  = [data.aws_ec2_instance_type.nodes[each.key].instance_type]
  labels          = { "braintrust/workload" = each.key }
  tags            = local.common_tags

  dynamic "taint" {
    for_each = each.value.ephemeral_storage_gib == null ? [] : [each.key]
    content {
      key    = "braintrust/workload"
      value  = taint.value
      effect = "NO_SCHEDULE"
    }
  }

  launch_template {
    id      = aws_launch_template.nodes[each.key].id
    version = aws_launch_template.nodes[each.key].latest_version
  }

  scaling_config {
    min_size     = each.value.node_count
    max_size     = each.value.node_count
    desired_size = each.value.node_count
  }

  update_config {
    max_unavailable = 1
  }

  node_repair_config {
    enabled = true
  }

  depends_on = [aws_iam_role_policy_attachment.nodes]
}

data "aws_eks_addon_version" "platform" {
  for_each           = toset(["vpc-cni", "coredns", "kube-proxy", "eks-pod-identity-agent", "metrics-server"])
  addon_name         = each.key
  kubernetes_version = var.kubernetes_version
}

resource "aws_eks_addon" "platform" {
  for_each                    = data.aws_eks_addon_version.platform
  cluster_name                = aws_eks_node_group.nodes["services"].cluster_name
  addon_name                  = each.key
  addon_version               = each.value.version
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "PRESERVE"
  tags                        = local.common_tags
}

resource "aws_vpc_security_group_ingress_rule" "private_api" {
  for_each                     = var.authorized_security_groups
  security_group_id            = aws_eks_cluster.data_plane.vpc_config[0].cluster_security_group_id
  referenced_security_group_id = each.value
  description                  = "Kubernetes API from ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  tags                         = local.common_tags
}
