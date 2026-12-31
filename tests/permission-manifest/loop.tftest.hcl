# Generation profile for the Loop runtime module. See iam.tftest.hcl.

mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_partition" {
    defaults = { partition = "aws-manifest", dns_suffix = "amazonaws.com" }
  }

  # Apply mode materializes concrete values, and the provider validates many of
  # them as ARNs. These defaults only keep that validation happy. The roles get
  # their own through override_resource.
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws-manifest:iam::123456789012:role/manifest-unoverridden" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws-manifest:logs:us-east-1:123456789012:log-group:manifest-unoverridden" }
  }
}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

run "loop_runtime_ecs" {
  command = apply
  module { source = "./modules/loop-runtime-ecs" }

  variables {
    deployment_name                          = "bt-manifest"
    kms_key_arn                              = "arn:aws-manifest:kms:us-east-1:123456789012:key/test"
    vpc_id                                   = "vpc-0123456789abcdef0"
    private_subnet_ids                       = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    ecs_cluster_arn                          = "arn:aws-manifest:ecs:us-east-1:123456789012:cluster/bt-manifest"
    ecs_cluster_name                         = "bt-manifest"
    container_image                          = "123456789012.dkr.ecr.us-east-1.amazonaws.com/loop-runtime:test"
    target_group_arn                         = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:targetgroup/loop-runtime/1234567890123456"
    alb_security_group_id                    = "sg-0123456789abcdef2"
    loop_runtime_http_listener_arn           = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:listener/app/loop-runtime/1234567890123456/1234567890123456"
    database_url_secret_arn                  = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:database"
    redis_url_secret_arn                     = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id              = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_tools_secret_arn                = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:function-tools"
    brainstore_s3_bucket_name                = "bt-manifest-brainstore"
    brainstore_s3_bucket_arn                 = "arn:aws-manifest:s3:::bt-manifest-brainstore"
    brainstore_s3_bucket_kms_key_arn         = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000004"
    code_bundle_bucket                       = "bt-manifest-code"
    code_bundle_bucket_arn                   = "arn:aws-manifest:s3:::bt-manifest-code"
    code_bundle_s3_bucket_kms_key_arn        = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000008"
    brainstore_reader_url                    = "http://brainstore.example.internal:9000"
    ai_proxy_url                             = "https://api.example.com/v1/proxy"
    braintrust_api_url                       = "https://api.example.com"
    sandbox_egress_gateway_target_group_arns = { "Loop Sandbox Egress Gateway" = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:targetgroup/loop-egress/1234567890123456" }
    brainstore_license_key_secret_arn        = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_license_key_secret_version    = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    brainstore_license_key_kms_key_arn       = "arn:aws-manifest:kms:us-east-1:123456789012:key/license"
    enable_execute_command                   = true
    diagnostics_transcript_log_group_name    = "/braintrust-byoc/bt-manifest/diagnostics"
    brainstore_locks_s3_path                 = "/custom-locks"
    function_secret_keys_secret_arn          = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:function-keyring-AbCdEf"
    service_token_secret_arn                 = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:service-token-keyring-AbCdEf"
    sandbox_ca_kms_key = {
      arn = "$${binding:loop_runtime_sandbox_ca_key.aws_kms_key.sandbox_ca.arn}"
    }
    sandbox_service = {
      endpoint              = "https://nodes.bt-manifest.sandbox.internal"
      image                 = "public.ecr.aws/braintrust/codex-runtime:test"
      egress_gateway_url    = "http://bt-manifest-sandbox-eg.example.internal:4002"
      client_tls_secret_arn = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:sandbox-client-tls"
      cluster_name          = "bt-manifest-sandbox"
      kubernetes_api_url    = "https://eks.example.internal"
      kubernetes_ca         = "test-ca"
    }
    extra_secrets = [{
      name      = "LOOP_EXTRA_TOKEN"
      valueFrom = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:loop-extra-AbCdEf:token::"
    }]
  }

  override_resource {
    target = aws_iam_role.task_execution
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-loop_runtime_ecs.task_execution"
      id  = "manifest-loop_runtime_ecs.task_execution"
    }
  }
  override_resource {
    target = aws_iam_role.task
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-loop_runtime_ecs.task"
      id  = "manifest-loop_runtime_ecs.task"
    }
  }

  override_data {
    target = data.aws_iam_policy_document.ecs_task_assume_role
    values = { json = "{\"ManifestDocument\":\"data.aws_iam_policy_document.ecs_task_assume_role\"}" }
  }
}
