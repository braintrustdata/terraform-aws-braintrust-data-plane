# The published installer runs inside the private VPC. It writes TLS bundles
# directly to Secrets Manager; Terraform stores only their ARNs.
resource "aws_secretsmanager_secret" "tls_seed" {
  name_prefix = "${var.deployment_name}-sandbox-tls-seed-"
  description = "Persistent Sandbox Service TLS bootstrap material"
  tags        = local.common_tags
}

resource "aws_secretsmanager_secret" "server_tls" {
  name_prefix = "${var.deployment_name}-sandbox-server-tls-"
  description = "Sandbox worker server TLS bundle"
  tags        = local.common_tags
}

resource "aws_secretsmanager_secret" "client_tls" {
  name_prefix = "${var.deployment_name}-sandbox-client-tls-"
  description = "Sandbox client TLS bundle"
  tags        = local.common_tags
}

resource "aws_iam_role" "tls" {
  name                 = "${var.deployment_name}-sandbox-tls"
  permissions_boundary = var.permissions_boundary_arn
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
  })
  tags = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "tls_logs" {
  role       = aws_iam_role.tls.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "tls" {
  name = "sandbox-tls-bundles"
  role = aws_iam_role.tls.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue"]
      Resource = [aws_secretsmanager_secret.tls_seed.arn, aws_secretsmanager_secret.server_tls.arn, aws_secretsmanager_secret.client_tls.arn]
    }]
  })
}

resource "aws_iam_role" "release" {
  name                 = "${var.deployment_name}-sandbox-release"
  permissions_boundary = var.permissions_boundary_arn
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
  })
  tags = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "release_vpc" {
  role       = aws_iam_role.release.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy" "release" {
  name = "sandbox-release"
  role = aws_iam_role.release.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Effect = "Allow", Action = ["eks:DescribeCluster", "eks:ListNodegroups"], Resource = aws_eks_cluster.sandbox.arn },
      {
        Effect   = "Allow"
        Action   = "eks:DescribeNodegroup"
        Resource = "arn:${data.aws_partition.current.partition}:eks:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:nodegroup/${local.cluster_name}/*"
      },
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = [aws_secretsmanager_secret.server_tls.arn, aws_secretsmanager_secret.client_tls.arn, var.brainstore_license_key_secret_arn]
      },
      ], var.brainstore_license_key_kms_key_arn == null ? [] : [{
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = var.brainstore_license_key_kms_key_arn
        Condition = { StringEquals = {
          "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
        } }
    }])
  })
}

resource "aws_eks_access_entry" "release" {
  cluster_name  = aws_eks_cluster.sandbox.name
  principal_arn = aws_iam_role.release.arn
  type          = "STANDARD"
  tags          = local.common_tags
}

resource "aws_eks_access_policy_association" "release" {
  cluster_name  = aws_eks_cluster.sandbox.name
  principal_arn = aws_eks_access_entry.release.principal_arn
  policy_arn    = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
  access_scope {
    type = "cluster"
  }
}

resource "aws_cloudwatch_log_group" "tls" {
  name              = "/aws/lambda/${var.deployment_name}-sandbox-tls"
  retention_in_days = var.log_retention_days
  tags              = local.common_tags
}

resource "aws_cloudwatch_log_group" "release" {
  name              = "/aws/lambda/${var.deployment_name}-sandbox-release"
  retention_in_days = var.log_retention_days
  tags              = local.common_tags
}

resource "aws_lambda_function" "tls" {
  function_name                  = "${var.deployment_name}-sandbox-tls"
  s3_bucket                      = local.release_bootstrap[0]
  s3_key                         = local.versions["bootstrap-key"]
  role                           = aws_iam_role.tls.arn
  runtime                        = "python3.13"
  handler                        = "handler.tls_handler"
  architectures                  = ["x86_64"]
  memory_size                    = 256
  timeout                        = 60
  reserved_concurrent_executions = 1
  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.tls.name
  }
  tags       = local.common_tags
  depends_on = [aws_iam_role_policy.tls, aws_iam_role_policy_attachment.tls_logs]
}

resource "aws_lambda_function" "release" {
  function_name                  = "${var.deployment_name}-sandbox-release"
  s3_bucket                      = local.release_bootstrap[0]
  s3_key                         = local.versions["bootstrap-key"]
  role                           = aws_iam_role.release.arn
  runtime                        = "python3.13"
  handler                        = "handler.handler"
  architectures                  = ["x86_64"]
  memory_size                    = 256
  timeout                        = 900
  reserved_concurrent_executions = 1
  environment {
    variables = {
      AWS_ENDPOINT_URL_SECRETS_MANAGER = "https://${aws_vpc_endpoint.secrets_manager.dns_entry[0].dns_name}"
    }
  }
  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [aws_security_group.system.id, aws_security_group.public_egress.id]
  }
  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.release.name
  }
  tags       = local.common_tags
  depends_on = [aws_iam_role_policy.release, aws_iam_role_policy_attachment.release_vpc]
}

# Terraform owns the worker pool. A hardware change creates the replacement
# pool before deleting the old one, which stops any sandboxes still running
# on it. Their last filesystem checkpoint remains; process state does not.
resource "aws_eks_node_group" "workers" {
  cluster_name           = aws_eks_cluster.sandbox.name
  node_role_arn          = aws_iam_role.nodes.arn
  subnet_ids             = var.private_subnet_ids
  ami_type               = "AL2023_x86_64_STANDARD"
  instance_types         = var.instance_types
  node_group_name_prefix = "sandbox-"
  launch_template {
    id      = aws_launch_template.workers.id
    version = aws_launch_template.workers.latest_version
  }
  labels = { "braintrust.io/workload" = "sandbox-service" }
  taint {
    key    = "braintrust.io/sandbox"
    value  = "true"
    effect = "NO_SCHEDULE"
  }
  scaling_config {
    min_size     = 1
    max_size     = 401
    desired_size = 1
  }
  update_config {
    max_unavailable = 1
  }
  # Launch template and Kubernetes version changes roll in place. EKS evicts
  # occupied workers after its drain timeout instead of failing the update.
  force_update_version = true
  node_repair_config {
    enabled = false
  }
  tags = local.common_tags

  lifecycle {
    create_before_destroy = true
    # The chart's node autoscaler owns desired capacity.
    ignore_changes = [scaling_config[0].desired_size]
  }

  depends_on = [
    aws_iam_role_policy_attachment.nodes,
    aws_iam_role_policy.cni,
    aws_iam_role_policy.public_registry,
    aws_iam_role_policy.inspector,
    aws_eks_addon.vpc_cni,
    aws_vpc_security_group_ingress_rule.cluster_from_nodes,
    aws_vpc_security_group_egress_rule.worker_dns,
    aws_vpc_security_group_ingress_rule.workers_from_controller,
    aws_vpc_security_group_egress_rule.nodes_to_cluster,
    aws_vpc_security_group_egress_rule.workers_public,
    aws_vpc_security_group_egress_rule.additional_public,
  ]
}

# Terraform invokes the installer directly on create, update and destroy.
# The installer must accept this event shape; see the release capability check.
resource "aws_lambda_invocation" "tls" {
  function_name   = aws_lambda_function.tls.function_name
  lifecycle_scope = "CRUD"
  input = jsonencode({
    ResourceProperties = {
      Hostname           = local.hostname
      SeedSecretArn      = aws_secretsmanager_secret.tls_seed.arn
      ServerTlsSecretArn = aws_secretsmanager_secret.server_tls.arn
      ClientTlsSecretArn = aws_secretsmanager_secret.client_tls.arn
      ProviderVersion    = local.versions["bootstrap-sha256"]
    }
  })
}

resource "aws_lambda_invocation" "release" {
  function_name   = aws_lambda_function.release.function_name
  lifecycle_scope = "CRUD"
  input = jsonencode({
    ResourceProperties = {
      ClusterName             = aws_eks_cluster.sandbox.name
      NodeGroupName           = aws_eks_node_group.workers.node_group_name
      ChartUrl                = local.release_template.Outputs.SandboxServiceChartUrl.Value
      HelmValues              = jsonencode(local.helm_values)
      ServerTlsSecretArn      = jsondecode(aws_lambda_invocation.tls.result).ServerTlsSecretArn
      ClientTlsSecretArn      = jsondecode(aws_lambda_invocation.tls.result).ClientTlsSecretArn
      LicenseKeySecretArn     = var.brainstore_license_key_secret_arn
      LicenseKeySecretVersion = var.brainstore_license_key_secret_version
      ProviderVersion         = local.versions["bootstrap-sha256"]
    }
  })
  depends_on = [
    aws_eks_access_policy_association.release,
    aws_eks_pod_identity_association.dns,
    aws_eks_pod_identity_association.autoscaler,
    aws_eks_pod_identity_association.filesystems,
    aws_iam_role_policy.dns,
    aws_iam_role_policy.autoscaler,
    aws_iam_role_policy.filesystems,
    aws_vpc_security_group_ingress_rule.system_dns,
    aws_vpc_security_group_egress_rule.system_dns,
    aws_vpc_security_group_egress_rule.controller_to_workers,
    aws_vpc_security_group_egress_rule.system_public,
    aws_vpc_security_group_ingress_rule.secrets_manager_from_system,
    aws_vpc_security_group_egress_rule.system_to_secrets_manager,
  ]
}
