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
    Statement = [{ Sid = "AllowLambdaAssumeRole", Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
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
      Sid      = "AllowManageTLSBundles"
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
    Statement = [{ Sid = "AllowLambdaAssumeRole", Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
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
      # The installer reads only the cluster endpoint and certificate authority.
      { Sid = "AllowDescribeSandboxCluster", Effect = "Allow", Action = "eks:DescribeCluster", Resource = aws_eks_cluster.sandbox.arn },
      {
        Sid      = "AllowReadInstallerSecrets"
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = [aws_secretsmanager_secret.server_tls.arn, aws_secretsmanager_secret.client_tls.arn, var.brainstore_license_key_secret_arn]
      },
      {
        # AZ rebalancing terminates workers that still host sandboxes, so the
        # installer suspends it on each worker pool's Auto Scaling group.
        Sid      = "AllowSuspendWorkerRebalancing"
        Effect   = "Allow"
        Action   = "autoscaling:SuspendProcesses"
        Resource = "arn:${data.aws_partition.current.partition}:autoscaling:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:autoScalingGroup:*:autoScalingGroupName/*"
        Condition = {
          StringEquals = { "autoscaling:ResourceTag/eks:cluster-name" = local.cluster_name }
          StringLike   = { "autoscaling:ResourceTag/eks:nodegroup-name" = "sandbox-*" }
        }
      },
      ], var.brainstore_license_key_kms_key_arn == null ? [] : [{
        Sid      = "AllowKMSDecryptForSecretsManager"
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

# The installer source lives in this module, like the GKE module's bootstrap.
# Both functions share one package; separate roles keep TLS writes out of the
# in-VPC Helm installer. scripts/build-sandbox-installer builds the committed
# zip, so callers with a fixed provider lock need no archive provider.
locals {
  installer_package = "${path.module}/installer/installer.zip"
}

resource "aws_lambda_function" "tls" {
  function_name    = "${var.deployment_name}-sandbox-tls"
  filename         = local.installer_package
  source_code_hash = filebase64sha256(local.installer_package)
  role             = aws_iam_role.tls.arn
  # The cffi wheel pinned in installer/VERSIONS.json targets this runtime.
  runtime                        = "python3.13"
  handler                        = "installer.tls_handler"
  architectures                  = ["x86_64"]
  memory_size                    = 256
  timeout                        = 120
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
  filename                       = local.installer_package
  source_code_hash               = filebase64sha256(local.installer_package)
  role                           = aws_iam_role.release.arn
  runtime                        = "python3.13"
  handler                        = "installer.release_handler"
  architectures                  = ["x86_64"]
  memory_size                    = 512
  timeout                        = 900
  reserved_concurrent_executions = 1
  environment {
    variables = {
      AWS_ENDPOINT_URL_SECRETS_MANAGER = "https://${aws_vpc_endpoint.secrets_manager.dns_entry[0].dns_name}"
    }
  }
  vpc_config {
    subnet_ids         = local.installer_subnet_ids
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
  # The published chart selects and tolerates this label and taint.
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
  # Launch template and Kubernetes version changes replace the pool (see
  # lifecycle). The chart's worker PodDisruptionBudget allows no evictions, so
  # an in-place roll would take EKS's full 15-minute drain per node. Force
  # covers any update that still stays in place.
  force_update_version = true
  node_repair_config {
    enabled = false
  }
  tags = local.common_tags

  lifecycle {
    create_before_destroy = true
    # The chart's node autoscaler owns desired capacity.
    ignore_changes = [scaling_config[0].desired_size]
    # Replace instead of rolling: the release installer moves workers to the
    # new pool and the controller drains the old one before it is deleted.
    replace_triggered_by = [aws_launch_template.workers.latest_version, aws_eks_cluster.sandbox.version]
  }

  timeouts {
    create = "60m"
    update = "60m"
    delete = "60m"
  }

  depends_on = [
    aws_iam_role_policy_attachment.nodes,
    aws_iam_role_policy.cni,
    aws_iam_role_policy.public_registry,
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
# Results hold only ARNs and a certificate revision; keys stay in Secrets Manager.
# The source hash re-runs both steps when the installer changes.
resource "aws_lambda_invocation" "tls" {
  function_name   = aws_lambda_function.tls.function_name
  lifecycle_scope = "CRUD"
  input = jsonencode({
    hostname         = local.hostname
    installer_sha256 = filesha256(local.installer_package)
    crypto_wheels    = local.installer_versions.crypto_wheels
    secrets = {
      seed   = aws_secretsmanager_secret.tls_seed.arn
      server = aws_secretsmanager_secret.server_tls.arn
      client = aws_secretsmanager_secret.client_tls.arn
    }
  })
}

resource "aws_lambda_invocation" "release" {
  function_name   = aws_lambda_function.release.function_name
  lifecycle_scope = "CRUD"
  input = jsonencode({
    cluster_name               = aws_eks_cluster.sandbox.name
    namespace                  = local.namespace
    node_group_name            = aws_eks_node_group.workers.node_group_name
    worker_autoscaling_group   = one(one(aws_eks_node_group.workers.resources).autoscaling_groups).name
    installer_sha256           = filesha256(local.installer_package)
    chart                      = { repository = local.versions["chart-repository"], digest = local.versions["chart-digest"] }
    helm                       = { url = local.installer_versions.helm_url, sha256 = local.installer_versions.helm_sha256 }
    helm_timeout_seconds       = 780
    helm_values                = local.helm_values
    server_tls_secret_arn      = jsondecode(aws_lambda_invocation.tls.result).server_tls_secret_arn
    client_tls_secret_arn      = jsondecode(aws_lambda_invocation.tls.result).client_tls_secret_arn
    tls_revision               = jsondecode(aws_lambda_invocation.tls.result).tls_revision
    license_key_secret_arn     = var.brainstore_license_key_secret_arn
    license_key_secret_version = var.brainstore_license_key_secret_version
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
    # Running sandboxes keep outbound access until the delete drain finishes.
    aws_lb_listener.egress_gateway,
    aws_vpc_security_group_ingress_rule.egress_gateway_from_workers,
    aws_vpc_security_group_egress_rule.workers_to_egress_gateway,
  ]

  lifecycle {
    precondition {
      condition = (
        startswith(local.versions["chart-repository"], "public.ecr.aws/") &&
        can(regex("^sha256:[0-9a-f]{64}$", local.versions["chart-digest"]))
      )
      error_message = "The Sandbox Service chart isn't pinned in modules/sandbox-service/VERSIONS.json. After the chart is published to ECR Public, run scripts/lock-sandbox-service-versions <version>."
    }
  }
}
