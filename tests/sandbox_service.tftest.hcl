mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_network_acls" {
    defaults = { ids = [] }
  }
  mock_resource "aws_network_acl" {
    defaults = { id = "acl-0123456789abcdef0" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-0123456789abcdef0" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/sandbox-test" }
  }
  mock_resource "aws_eks_cluster" {
    defaults = {
      arn                   = "arn:aws:eks:us-east-1:123456789012:cluster/bt-test-sandbox"
      endpoint              = "https://eks.example.internal"
      certificate_authority = [{ data = "test-ca" }]
    }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/bt-test-sandbox-eg/1111111111111111" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-sandbox-eg/2222222222222222" }
  }
  mock_resource "aws_vpc_endpoint" {
    defaults = {
      dns_entry = [{ dns_name = "vpce-secrets.example.internal", hosted_zone_id = "ZEXAMPLE" }]
    }
  }
  mock_resource "aws_lambda_invocation" {
    defaults = {
      result = "{\"server_tls_secret_arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:sandbox-server\",\"client_tls_secret_arn\":\"arn:aws:secretsmanager:us-east-1:123456789012:secret:sandbox-client\",\"tls_revision\":\"test-revision\"}"
    }
  }
  mock_resource "aws_eks_node_group" {
    defaults = {
      node_group_name = "sandbox-test-workers"
      resources       = [{ autoscaling_groups = [{ name = "eks-sandbox-test-workers-0000" }], remote_access_security_group_id = "" }]
    }
  }
}

mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  checkpoint_bucket_id                  = "bt-test-sandbox-checkpoints"
  checkpoint_bucket_arn                 = "arn:aws:s3:::bt-test-sandbox-checkpoints"
  brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  brainstore_license_key_secret_version = "license-version"
  deployment_name                       = "bt-test"
  vpc_id                                = "vpc-0123456789abcdef0"
  private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"]
  data_plane_subnet_ids                 = ["subnet-main-one", "subnet-main-two", "subnet-main-three"]
  authorized_security_groups = {
    "Loop Runtime" = "sg-0123456789abcdef0"
  }
  permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary"
  custom_tags              = { Example = "sandbox" }
}

run "private_cluster_and_safe_worker_release" {
  command = apply
  module {
    source = "./modules/sandbox-service"
  }

  assert {
    condition = (
      jsondecode(aws_lambda_invocation.release.input).chart == "oci://public.ecr.aws/braintrust/helm/sandbox-service" &&
      jsondecode(aws_lambda_invocation.release.input).chart_version == trimprefix(jsondecode(file("modules/sandbox-service/VERSIONS.json"))["sandbox-service"], "v") &&
      jsondecode(aws_lambda_invocation.release.input).helm_values.image == "public.ecr.aws/braintrust/sandbox-service:${jsondecode(file("modules/sandbox-service/VERSIONS.json"))["sandbox-service"]}" &&
      output.sandbox_image == "public.ecr.aws/braintrust/codex-runtime@${jsondecode(file("modules/sandbox-service/VERSIONS.json"))["codex-runtime"]}" &&
      can(regex("@sha256:[0-9a-f]{64}$", jsondecode(aws_lambda_invocation.release.input).helm_values.prewarmTemplates[0].image)) &&
      jsondecode(aws_lambda_invocation.release.input).helm_values.checkpointStore == "s3://${var.checkpoint_bucket_id}/sandbox-filesystems" &&
      !strcontains(aws_iam_role_policy.filesystems.policy, "kms:")
    )
    error_message = "The chart, worker image and digest-pinned guest must all come from VERSIONS.json, and the chart from ECR Public. Checkpoints use s3://<bucket>/sandbox-filesystems, and an SSE-S3 bucket adds no KMS grant."
  }
  assert {
    condition = (
      endswith(aws_lambda_function.tls.filename, "modules/sandbox-service/installer/installer.zip") &&
      aws_lambda_function.release.source_code_hash == filebase64sha256("modules/sandbox-service/installer/installer.zip") &&
      aws_lambda_function.tls.handler == "installer.tls_handler" &&
      aws_lambda_function.release.handler == "installer.release_handler" &&
      aws_lambda_function.tls.runtime == "python3.13" &&
      jsondecode(aws_lambda_invocation.tls.input).installer_sha256 == filesha256("modules/sandbox-service/installer/installer.zip") &&
      jsondecode(aws_lambda_invocation.release.input).installer_sha256 == filesha256("modules/sandbox-service/installer/installer.zip") &&
      jsondecode(aws_lambda_invocation.release.input).helm.sha256 == local.installer_versions.helm_sha256 &&
      length(jsondecode(aws_lambda_invocation.tls.input).crypto_wheels) == 2 &&
      jsondecode(aws_lambda_invocation.release.input).helm_timeout_seconds < aws_lambda_function.release.timeout
    )
    error_message = "Both functions must run the in-module installer, re-run when it changes, and finish Helm within the Lambda timeout."
  }

  assert {
    condition = (
      aws_lb.egress_gateway.internal &&
      aws_lb.egress_gateway.load_balancer_type == "network" &&
      aws_vpc_security_group_ingress_rule.egress_gateway_from_workers.referenced_security_group_id == aws_security_group.workers.id &&
      aws_vpc_security_group_egress_rule.workers_to_egress_gateway.referenced_security_group_id == aws_security_group.egress_gateway.id &&
      aws_vpc_security_group_egress_rule.workers_to_egress_gateway.from_port == 4002 &&
      output.egress_gateway_target_group_arn == aws_lb_target_group.egress_gateway.arn
    )
    error_message = "Sandbox Service must provide its own private forward-proxy endpoint with worker-only ingress."
  }
  assert {
    condition = (
      !aws_vpc_endpoint.secrets_manager.private_dns_enabled &&
      toset(aws_vpc_endpoint.secrets_manager.subnet_ids) == toset([var.private_subnet_ids[0]]) &&
      toset(aws_lambda_function.release.vpc_config[0].subnet_ids) == toset([var.private_subnet_ids[0]]) &&
      length(aws_eks_node_group.workers.subnet_ids) == 3 &&
      aws_vpc_security_group_ingress_rule.secrets_manager_from_system.referenced_security_group_id == aws_security_group.system.id &&
      aws_vpc_security_group_egress_rule.system_to_secrets_manager.referenced_security_group_id == aws_security_group.secrets_manager.id &&
      aws_lambda_function.release.environment[0].variables.AWS_ENDPOINT_URL_SECRETS_MANAGER == "https://vpce-secrets.example.internal" &&
      jsondecode(aws_vpc_endpoint.secrets_manager.policy).Statement[0].Principal.AWS == aws_iam_role.release.arn &&
      toset(jsondecode(aws_vpc_endpoint.secrets_manager.policy).Statement[0].Resource) == toset([aws_secretsmanager_secret.server_tls.arn, aws_secretsmanager_secret.client_tls.arn, var.brainstore_license_key_secret_arn])
    )
    error_message = "The installer must reach only its TLS secrets through a private endpoint without changing existing VPC DNS."
  }
  assert {
    condition = (
      aws_eks_cluster.sandbox.vpc_config[0].endpoint_private_access &&
      !aws_eks_cluster.sandbox.vpc_config[0].endpoint_public_access &&
      !aws_eks_cluster.sandbox.access_config[0].bootstrap_cluster_creator_admin_permissions
    )
    error_message = "The Sandbox Service cluster must use a private endpoint and explicit IAM access."
  }
  assert {
    condition = (
      aws_eks_node_group.workers.node_group_name_prefix == "sandbox-" &&
      one(aws_eks_node_group.workers.taint).key == "braintrust.io/sandbox" &&
      aws_eks_node_group.workers.labels["braintrust.io/workload"] == "sandbox-service" &&
      aws_lambda_invocation.release.lifecycle_scope == "CRUD" &&
      aws_lambda_invocation.tls.lifecycle_scope == "CRUD" &&
      jsondecode(aws_lambda_invocation.release.input).node_group_name == aws_eks_node_group.workers.node_group_name &&
      jsondecode(aws_lambda_invocation.release.input).worker_autoscaling_group == "eks-sandbox-test-workers-0000" &&
      jsondecode(aws_lambda_invocation.release.input).tls_revision == "test-revision" &&
      output.client_tls_secret_arn == "arn:aws:secretsmanager:us-east-1:123456789012:secret:sandbox-client"
    )
    error_message = "Terraform must own the tainted worker pool and invoke the installer for its whole lifecycle."
  }
  assert {
    condition = (
      jsondecode(aws_lambda_invocation.release.input).helm_values.nodeAutoscaler.enabled &&
      contains(jsondecode(aws_lambda_invocation.release.input).helm_values.nodeAutoscaler.extraArgs, "--cloud-provider=aws") &&
      contains(
        jsondecode(aws_lambda_invocation.release.input).helm_values.nodeAutoscaler.extraArgs,
        "--node-group-auto-discovery=asg:tag=k8s.io/cluster-autoscaler/enabled,k8s.io/cluster-autoscaler/${aws_eks_cluster.sandbox.name}",
      )
    )
    error_message = "The node autoscaler must discover the cluster's tagged node groups, or it never changes worker capacity."
  }
  assert {
    condition = (
      jsondecode(aws_iam_role_policy.release.policy).Statement[0] == { Sid = "AllowDescribeSandboxCluster", Effect = "Allow", Action = "eks:DescribeCluster", Resource = aws_eks_cluster.sandbox.arn } &&
      [for statement in jsondecode(aws_iam_role_policy.release.policy).Statement : statement.Action if can(regex("^(eks:|autoscaling:)", one(flatten([statement.Action]))))] == ["eks:DescribeCluster", "autoscaling:SuspendProcesses"] &&
      jsondecode(aws_iam_role_policy.release.policy).Statement[2].Condition == {
        StringEquals = { "autoscaling:ResourceTag/eks:cluster-name" = aws_eks_cluster.sandbox.name }
        StringLike   = { "autoscaling:ResourceTag/eks:nodegroup-name" = "sandbox-*" }
      } &&
      length(aws_eks_access_entry.operator) == 0
    )
    error_message = "The installer may only describe its cluster and suspend AZ rebalancing on its pools; operator access is opt-in."
  }
  assert {
    condition = (
      jsondecode(aws_lambda_invocation.release.input).license_key_secret_arn == var.brainstore_license_key_secret_arn &&
      jsondecode(aws_lambda_invocation.release.input).license_key_secret_version == var.brainstore_license_key_secret_version &&
      !contains(keys(jsondecode(aws_lambda_invocation.release.input)), "license_key") &&
      one([for env in jsondecode(aws_lambda_invocation.release.input).helm_values.env : env if env.name == "BRAINSTORE_LICENSE_KEY"]).valueFrom.secretKeyRef.name == "sandbox-telemetry" &&
      one([for env in jsondecode(aws_lambda_invocation.release.input).helm_values.env : env if env.name == "BRAINTRUST_ENV"]).value == "customer"
    )
    error_message = "Worker telemetry must use the deployment license through a Kubernetes Secret and never pass its value through Terraform."
  }
  assert {
    condition = (
      aws_launch_template.workers.cpu_options[0].nested_virtualization == "enabled" &&
      aws_launch_template.workers.metadata_options[0].http_tokens == "required" &&
      aws_launch_template.workers.metadata_options[0].http_put_response_hop_limit == 1 &&
      contains(aws_launch_template.workers.vpc_security_group_ids, aws_security_group.workers.id) &&
      !contains(aws_launch_template.workers.vpc_security_group_ids, aws_security_group.system.id)
    )
    error_message = "Workers need nested virtualization, protected instance metadata and a separate security group."
  }
  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.workers_from_authorized_security_groups["Loop Runtime"].referenced_security_group_id == "sg-0123456789abcdef0" &&
      aws_vpc_security_group_ingress_rule.workers_from_authorized_security_groups["Loop Runtime"].from_port == 9400 &&
      aws_vpc_security_group_egress_rule.nodes_to_cluster["workers"].referenced_security_group_id == aws_eks_cluster.sandbox.vpc_config[0].cluster_security_group_id &&
      aws_vpc_security_group_egress_rule.worker_dns["tcp"].referenced_security_group_id == aws_security_group.system.id &&
      alltrue([for cidr in ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "0.0.0.0/0"] : !contains(local.public_ipv4_cidrs, cidr)])
    )
    error_message = "Worker private access must be limited to the authorized callers, Kubernetes API and cluster DNS."
  }
  assert {
    condition = (
      length(aws_ec2_managed_prefix_list.public_ipv4["first"].entry) == 52 &&
      length(aws_ec2_managed_prefix_list.public_ipv4["second"].entry) == 51 &&
      aws_iam_role.nodes.permissions_boundary == var.permissions_boundary_arn &&
      aws_iam_role.release.permissions_boundary == var.permissions_boundary_arn &&
      aws_iam_role.tls.permissions_boundary == var.permissions_boundary_arn &&
      aws_lambda_function.release.tags.BraintrustDeploymentName == var.deployment_name &&
      aws_cloudwatch_log_group.cluster.tags.BraintrustDeploymentName == var.deployment_name &&
      one([for spec in aws_launch_template.workers.tag_specifications : spec.tags if spec.resource_type == "volume"]).BraintrustDeploymentName == var.deployment_name &&
      aws_route53_zone.sandbox.force_destroy &&
      aws_route53_zone.sandbox.tags.Example == "sandbox"
    )
    error_message = "The service must stay within prefix-list SG quotas and preserve deployment tags and IAM boundaries."
  }
  assert {
    condition = (
      toset(jsondecode(aws_iam_role_policy.tls.policy).Statement[0].Resource) == toset([
        aws_secretsmanager_secret.tls_seed.arn,
        aws_secretsmanager_secret.server_tls.arn,
        aws_secretsmanager_secret.client_tls.arn,
      ]) &&
      aws_eks_pod_identity_association.filesystems.service_account == "sandbox-service" &&
      jsondecode(aws_iam_role_policy.filesystems.policy).Statement[1].Resource == "${var.checkpoint_bucket_arn}/sandbox-filesystems/*"
    )
    error_message = "TLS access and Loop service reads must be scoped to this deployment."
  }
  assert {
    condition = (
      jsondecode(aws_lambda_invocation.release.input).helm_values.workerNodeSelector == { "eks.amazonaws.com/nodegroup" = aws_eks_node_group.workers.node_group_name } &&
      jsondecode(aws_lambda_invocation.release.input).helm_values.controller.env[0].value == "600" &&
      aws_eks_node_group.system.node_group_name_prefix == "sandbox-system-" &&
      aws_eks_node_group.workers.labels["braintrust.io/workload"] == "sandbox-service" &&
      jsondecode(aws_lambda_invocation.release.input).helm_values.filesystemRetention &&
      jsondecode(aws_lambda_invocation.release.input).helm_values.checkpointStore == output.checkpoint_store &&
      jsondecode(aws_lambda_invocation.release.input).helm_values.workerNodeReaderGroup == "braintrust:sandbox-worker-node-readers" &&
      jsondecode(aws_lambda_invocation.release.input).helm_values.prewarmTemplates[0].policy.networking.type == "disabled" &&
      aws_lambda_function.tls.handler == "installer.tls_handler" &&
      output.endpoint == "https://nodes.bt-test.sandbox.internal:9400"
    )
    error_message = "The installed chart must target the current pool and provision restricted sandboxes with automatic TLS."
  }
}

run "operator_access" {
  command = apply
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    operator_role_arn                  = "arn:aws:iam::123456789012:role/sandbox-operator"
    brainstore_license_key_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/license"
    checkpoint_bucket_kms_key_arn      = "arn:aws:kms:us-east-1:123456789012:key/checkpoints"
    internal_observability_enabled     = true
    internal_observability_env_name    = "test"
    monitoring_telemetry               = ""
    authorized_security_groups = {
      "Operator" = "sg-operator"
    }
  }
  assert {
    condition = (
      aws_eks_access_entry.operator[0].principal_arn == var.operator_role_arn &&
      aws_eks_access_policy_association.operator[0].access_scope[0].type == "cluster" &&
      aws_vpc_security_group_ingress_rule.workers_from_authorized_security_groups["Operator"].from_port == 9400 &&
      aws_vpc_security_group_ingress_rule.cluster_from_authorized_security_groups["Operator"].from_port == 443
    )
    error_message = "Optional operators need private network and cluster access."
  }
  assert {
    condition = (
      one([for statement in jsondecode(aws_iam_role_policy.release.policy).Statement : statement if statement.Action == "kms:Decrypt"]).Resource == var.brainstore_license_key_kms_key_arn &&
      one([for statement in jsondecode(aws_iam_role_policy.release.policy).Statement : statement if statement.Action == "kms:Decrypt"]).Condition.StringEquals["kms:ViaService"] == "secretsmanager.us-east-1.amazonaws.com" &&
      jsondecode(aws_iam_role_policy.filesystems.policy).Statement[2].Resource == var.checkpoint_bucket_kms_key_arn &&
      jsondecode(aws_iam_role_policy.filesystems.policy).Statement[2].Condition.StringLike["kms:EncryptionContext:aws:s3:arn"] == [var.checkpoint_bucket_arn, "${var.checkpoint_bucket_arn}/sandbox-filesystems/*"] &&
      one([for env in local.helm_values.env : env if env.name == "BRAINTRUST_ENV"]).value == "test" &&
      one([for env in local.helm_values.env : env if env.name == "BRAINSTORE_PULSE_OBSERVABILITY_ONLY"]).value == "true" &&
      one([for env in local.helm_values.env : env if env.name == "BRAINSTORE_CONTROL_PLANE_TELEMETRY"]).value == ",metrics,traces"
    )
    error_message = "Encrypted checkpoint and license access must stay scoped to their keys and AWS services, while worker telemetry follows the existing deployment settings."
  }
}

run "rejects_subnet_in_another_vpc" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  override_data {
    target = data.aws_subnet.private["1"]
    values = { vpc_id = "vpc-other" }
  }
  expect_failures = [data.aws_subnet.private["1"]]
}

run "rejects_duplicate_subnets" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    private_subnet_ids = ["subnet-one", "subnet-one", "subnet-three"]
  }
  expect_failures = [var.private_subnet_ids]
}

run "rejects_missing_subnet" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    private_subnet_ids = ["subnet-one", "subnet-two", ""]
  }
  expect_failures = [var.private_subnet_ids]
}

run "accepts_m8id_and_r8id_workers" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    instance_types = ["m8id.2xlarge", "m8id.4xlarge", "r8id.2xlarge"]
  }

  assert {
    condition     = aws_eks_node_group.workers.instance_types == tolist(["m8id.2xlarge", "m8id.4xlarge", "r8id.2xlarge"])
    error_message = "m8id and r8id sizes have local NVMe and nested virtualization, so the workers accept them."
  }
}

run "checkpoint_kms_grant_uses_the_supplied_key" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    checkpoint_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/checkpoint-key"
  }
  assert {
    condition = (
      strcontains(aws_iam_role_policy.filesystems.policy, "kms:Decrypt") &&
      strcontains(aws_iam_role_policy.filesystems.policy, "kms:GenerateDataKey") &&
      strcontains(aws_iam_role_policy.filesystems.policy, var.checkpoint_bucket_kms_key_arn) &&
      strcontains(aws_iam_role_policy.filesystems.policy, "${var.checkpoint_bucket_arn}/sandbox-filesystems/*")
    )
    error_message = "A customer-managed checkpoint key must be the only KMS resource the worker role can use, and only for that bucket."
  }
}

run "rejects_unsupported_worker_type" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    instance_types = ["t3.medium"]
  }
  expect_failures = [var.instance_types]
}

run "rejects_shared_application_subnet" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    private_subnet_ids = ["subnet-main-one", "subnet-two", "subnet-three"]
  }
  expect_failures = [var.private_subnet_ids]
}

run "custom_acl_blocks_first_plan" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    manage_existing_subnet_network_acl = true
  }
  override_data {
    target = data.aws_network_acls.custom[0]
    values = { ids = ["acl-external"] }
  }
  expect_failures = [aws_network_acl.sandbox[0]]
}

run "default_acl_allows_sandbox_associations" {
  command = apply
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    manage_existing_subnet_network_acl = true
  }
  override_data {
    target = data.aws_vpc.sandbox[0]
    values = { cidr_block = "10.0.0.0/16" }
  }
  override_data {
    target = data.aws_subnet.private["0"]
    values = {
      vpc_id            = "vpc-0123456789abcdef0"
      availability_zone = "us-east-1a"
      cidr_block        = "10.0.31.0/26"
    }
  }
  override_data {
    target = data.aws_subnet.private["1"]
    values = {
      vpc_id            = "vpc-0123456789abcdef0"
      availability_zone = "us-east-1b"
      cidr_block        = "10.0.31.64/26"
    }
  }
  override_data {
    target = data.aws_subnet.private["2"]
    values = {
      vpc_id            = "vpc-0123456789abcdef0"
      availability_zone = "us-east-1c"
      cidr_block        = "10.0.31.128/26"
    }
  }
  override_data {
    target = data.aws_subnet.data_plane["0"]
    values = {
      vpc_id            = "vpc-0123456789abcdef0"
      availability_zone = "us-east-1a"
      cidr_block        = "10.0.1.0/24"
    }
  }
  override_data {
    target = data.aws_subnet.data_plane["1"]
    values = {
      vpc_id            = "vpc-0123456789abcdef0"
      availability_zone = "us-east-1b"
      cidr_block        = "10.0.2.0/24"
    }
  }
  override_data {
    target = data.aws_subnet.data_plane["2"]
    values = {
      vpc_id            = "vpc-0123456789abcdef0"
      availability_zone = "us-east-1c"
      cidr_block        = "10.0.3.0/24"
    }
  }
  assert {
    condition = (
      length(aws_network_acl_association.sandbox) == 3 &&
      alltrue([for a in aws_network_acl_association.sandbox : a.network_acl_id == aws_network_acl.sandbox[0].id]) &&
      length(terraform_data.initial_custom_acls[0].input) == 0 &&
      aws_network_acl.sandbox[0].tags == tomap(merge(local.common_tags, { Name = "${var.deployment_name}-sandbox" })) &&
      length(aws_network_acl_rule.sandbox) == 35 &&
      aws_network_acl_rule.sandbox["in-101"].cidr_block == "10.0.31.0/26" &&
      aws_network_acl_rule.sandbox["in-201"].cidr_block == "10.0.1.0/24" &&
      aws_network_acl_rule.sandbox["in-201"].from_port == 9400 &&
      aws_network_acl_rule.sandbox["out-201"].to_port == 4002 &&
      aws_network_acl_rule.sandbox["in-221"].from_port == 443 &&
      aws_network_acl_rule.sandbox["out-211"].from_port == 32768 &&
      aws_network_acl_rule.sandbox["out-300"].cidr_block == "10.0.0.0/16" &&
      aws_network_acl_rule.sandbox["out-300"].rule_action == "deny" &&
      aws_network_acl_rule.sandbox["in-400"].from_port == 1024 &&
      aws_network_acl_rule.sandbox["out-400"].to_port == 443
    )
    error_message = "Attach one ACL to all three subnets using the discovered sandbox, application and VPC ranges."
  }
}

run "accepts_own_acl_on_replan" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    manage_existing_subnet_network_acl = true
  }
  override_data {
    target = data.aws_network_acls.custom[0]
    values = { ids = ["acl-0123456789abcdef0"] }
  }
  assert {
    condition     = length(terraform_data.initial_custom_acls[0].input) == 0 && aws_network_acl.sandbox[0].id == "acl-0123456789abcdef0"
    error_message = "A replan must retain the original snapshot and recognize the managed ACL by ID."
  }
}

run "reject_external_acl_after_adoption" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    manage_existing_subnet_network_acl = true
  }
  override_data {
    target = data.aws_network_acls.custom[0]
    values = { ids = ["acl-external"] }
  }
  expect_failures = [aws_network_acl.sandbox[0]]
}

run "reject_mixed_acl_ownership" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    manage_existing_subnet_network_acl = true
  }
  override_data {
    target = data.aws_network_acls.custom[0]
    values = { ids = ["acl-external", "acl-0123456789abcdef0"] }
  }
  expect_failures = [aws_network_acl.sandbox[0]]
}

run "opt_out_releases_all_associations" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    manage_existing_subnet_network_acl = false
  }
  assert {
    condition = (
      length(data.aws_network_acls.custom) == 0 &&
      length(terraform_data.initial_custom_acls) == 0 &&
      length(aws_network_acl.sandbox) == 0 &&
      length(aws_network_acl_rule.sandbox) == 0 &&
      length(aws_network_acl_association.sandbox) == 0
    )
    error_message = "Opting out must leave ACL ownership to the caller."
  }
}

run "version_override_moves_worker_and_guest_images" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    version_override = "0123456789abcdef0123456789abcdef01234567"
  }
  override_data {
    target = data.http.guest_token
    values = { status_code = 200, response_body = "{\"token\":\"test\"}" }
  }
  override_data {
    target = data.http.guest_manifest
    values = {
      status_code      = 200
      response_headers = { "Docker-Content-Digest" = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }
    }
  }

  assert {
    condition = (
      jsondecode(aws_lambda_invocation.release.input).helm_values.image == "public.ecr.aws/braintrust/sandbox-service:0123456789abcdef0123456789abcdef01234567" &&
      output.sandbox_image == "public.ecr.aws/braintrust/codex-runtime@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" &&
      jsondecode(aws_lambda_invocation.release.input).chart_version == trimprefix(jsondecode(file("modules/sandbox-service/VERSIONS.json"))["sandbox-service"], "v")
    )
    error_message = "version_override must move the worker image and the digest-pinned guest, and leave the chart on the pinned release."
  }
}

run "empty_version_override_uses_the_pinned_release" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    version_override = ""
  }

  assert {
    condition = (
      jsondecode(aws_lambda_invocation.release.input).helm_values.image == "public.ecr.aws/braintrust/sandbox-service:${jsondecode(file("modules/sandbox-service/VERSIONS.json"))["sandbox-service"]}" &&
      output.sandbox_image == "public.ecr.aws/braintrust/codex-runtime@${jsondecode(file("modules/sandbox-service/VERSIONS.json"))["codex-runtime"]}"
    )
    error_message = "An empty version_override must use VERSIONS.json."
  }
}

run "version_override_requires_a_published_guest" {
  command = plan
  module {
    source = "./modules/sandbox-service"
  }
  variables {
    version_override = "v0.0.0-missing"
  }
  override_data {
    target = data.http.guest_token
    values = { status_code = 200, response_body = "{\"token\":\"test\"}" }
  }
  override_data {
    target = data.http.guest_manifest
    values = { status_code = 404, response_headers = {} }
  }
  expect_failures = [data.http.guest_manifest]
}
