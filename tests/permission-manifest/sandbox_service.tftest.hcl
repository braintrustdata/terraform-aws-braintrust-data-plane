# Generation profile for modules/sandbox-service. See iam.tftest.hcl.
#
# The run sets both optional KMS keys and the operator role, so the manifest
# shows the statements that only those inputs add. The license inputs are the
# existing license secret and its key, which the root passes when the
# deployment supplies one, and the checkpoint key is the main key.

mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_partition" {
    defaults = { partition = "aws-manifest", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-0123456789abcdef0" }
  }

  mock_resource "aws_eks_cluster" {
    defaults = {
      endpoint              = "https://eks.example.internal"
      certificate_authority = [{ data = "test-ca" }]
    }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/bt-manifest-sandbox-eg/1111111111111111" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-manifest-sandbox-eg/2222222222222222" }
  }
  mock_resource "aws_vpc_endpoint" {
    defaults = {
      dns_entry = [{ dns_name = "vpce-secrets.example.internal", hosted_zone_id = "ZEXAMPLE" }]
    }
  }
  mock_resource "aws_lambda_invocation" {
    defaults = {
      result = "{\"server_tls_secret_arn\":\"arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:manifest-sandbox_service-server_tls\",\"client_tls_secret_arn\":\"arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:manifest-sandbox_service-client_tls\",\"tls_revision\":\"test-revision\"}"
    }
  }
  mock_resource "aws_eks_node_group" {
    defaults = {
      node_group_name = "sandbox-manifest-workers"
      resources       = [{ autoscaling_groups = [{ name = "eks-sandbox-manifest-workers-0000" }], remote_access_security_group_id = "" }]
    }
  }

  # Apply mode materializes concrete values, and the provider validates many of
  # them as ARNs. These defaults only keep that validation happy. The resources
  # that a policy names get their own through override_resource.
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws-manifest:iam::123456789012:role/manifest-unoverridden" }
  }
}

mock_provider "random" {}

# The release lookup reads the published release metadata. This is the subset the
# module parses, from the same release as tests/sandbox_service.tftest.hcl.
mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code   = 200
      response_body = <<-YAML
      Outputs:
        SandboxServiceChartUrl:
          Value: https://braintrust-cf-us-east-1.s3.amazonaws.com/sandbox-service/062fbf5e1090e1f624eda6d6f9dfe7af05921e3d90a6405d330feb7866775ad2/sandbox-service-0.1.0.tgz
        SandboxServiceHelmValues:
          Value:
            Fn::Sub:
              - |
                {
                  "hostname": "nodes.$${AWS::StackName}.sandbox.internal",
                  "image": "public.ecr.aws/braintrust/sandbox-service:053f8aef2ad66bb17ef868e35e0c3f9263e05c93",
                  "prewarmTemplates": [{
                    "image": "public.ecr.aws/braintrust/codex-runtime@sha256:6d7c649f35f335377d48fadd9b251e4ad4987d03427cc9ea730b87024c0811b5",
                    "resources": {
                      "vcpu_count": $${LoopRuntimeSandboxVcpuCount},
                      "memory_mib": $${LoopRuntimeSandboxMemoryMiB}
                    }
                  }]
                }
              - {}
      YAML
    }
  }
}

run "sandbox_service_cluster_and_installer" {
  command = apply
  module { source = "./modules/sandbox-service" }

  variables {
    deployment_name                       = "bt-manifest"
    version_tag                           = "v2.24.0"
    vpc_id                                = "vpc-0123456789abcdef0"
    private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"]
    data_plane_subnet_ids                 = ["subnet-0123456789abcdef3", "subnet-0123456789abcdef4", "subnet-0123456789abcdef5"]
    authorized_security_groups            = { "Loop Runtime" = "sg-0123456789abcdef0" }
    operator_role_arn                     = "arn:aws-manifest:iam::123456789012:role/sandbox-operator"
    checkpoint_bucket_id                  = "sandbox-filesystems-bucket"
    checkpoint_bucket_arn                 = "arn:aws-manifest:s3:::sandbox-filesystems-bucket"
    checkpoint_bucket_kms_key_arn         = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000001"
    brainstore_license_key_secret_arn     = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:existing-license-key-AbCdEf"
    brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    brainstore_license_key_kms_key_arn    = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000003"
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
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-sandbox_service.cluster"
      id  = "manifest-sandbox_service.cluster"
    }
  }
  override_resource {
    target = aws_iam_role.nodes
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-sandbox_service.nodes"
      id  = "manifest-sandbox_service.nodes"
    }
  }
  override_resource {
    target = aws_iam_role.dns
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-sandbox_service.dns"
      id  = "manifest-sandbox_service.dns"
    }
  }
  override_resource {
    target = aws_iam_role.autoscaler
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-sandbox_service.autoscaler"
      id  = "manifest-sandbox_service.autoscaler"
    }
  }
  override_resource {
    target = aws_iam_role.tls
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-sandbox_service.tls"
      id  = "manifest-sandbox_service.tls"
    }
  }
  override_resource {
    target = aws_iam_role.release
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-sandbox_service.release"
      id  = "manifest-sandbox_service.release"
    }
  }
  override_resource {
    target = aws_iam_role.filesystems
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-sandbox_service.filesystems"
      id  = "manifest-sandbox_service.filesystems"
    }
  }

  # The resources whose ARN or id a policy names, so each resolves to a binding.
  override_resource {
    target = aws_eks_cluster.sandbox
    values = {
      arn                   = "arn:aws-manifest:eks:us-east-1:123456789012:cluster/manifest-sandbox_service-sandbox"
      endpoint              = "https://eks.example.internal"
      certificate_authority = [{ data = "test-ca" }]
    }
  }
  override_resource {
    target = aws_route53_zone.sandbox
    values = { arn = "arn:aws-manifest:route53:::hostedzone/manifest-sandbox_service-sandbox" }
  }
  override_resource {
    target = aws_secretsmanager_secret.tls_seed
    values = { arn = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:manifest-sandbox_service-tls_seed" }
  }
  override_resource {
    target = aws_secretsmanager_secret.server_tls
    values = { arn = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:manifest-sandbox_service-server_tls" }
  }
  override_resource {
    target = aws_secretsmanager_secret.client_tls
    values = { arn = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:manifest-sandbox_service-client_tls" }
  }
  override_resource {
    target = aws_security_group.system
    values = { id = "manifest-sandbox_service-system" }
  }
  override_resource {
    target = aws_security_group.workers
    values = { id = "manifest-sandbox_service-workers" }
  }
  override_resource {
    target = aws_security_group.public_egress
    values = { id = "manifest-sandbox_service-public_egress" }
  }
}
