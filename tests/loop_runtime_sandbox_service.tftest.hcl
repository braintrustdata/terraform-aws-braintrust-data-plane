mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/loop-test" } }
}

variables {
  sandbox_env_vars                              = { EXO_SANDBOX_PROVIDER = "aws-lambda-microvm", EXO_SANDBOX_IMAGE = "lambda-microvm" }
  deployment_name                               = "bt-test"
  kms_key_arn                                   = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
  vpc_id                                        = "vpc-11111111111111111"
  private_subnet_ids                            = ["subnet-11111111111111111", "subnet-22222222222222222"]
  ecs_cluster_arn                               = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
  ecs_cluster_name                              = "bt-test"
  container_image                               = "public.ecr.aws/braintrust/loop-runtime:test"
  target_group_arn                              = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop/1111111111111111"
  alb_security_group_id                         = "sg-11111111111111111"
  loop_runtime_http_listener_arn                = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-test-loop/1111111111111111/1111111111111111"
  sandbox_egress_gateway_target_group_arns      = { "Loop Sandbox Egress Gateway" = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop-egress/2222222222222222" }
  database_url_secret_arn                       = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
  redis_url_secret_arn                          = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
  redis_url_secret_version_id                   = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  function_tools_secret_arn                     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
  brainstore_s3_bucket_name                     = "bt-test-brainstore"
  brainstore_s3_bucket_arn                      = "arn:aws:s3:::bt-test-brainstore"
  code_bundle_bucket                            = "bt-test-code-bundles"
  code_bundle_bucket_arn                        = "arn:aws:s3:::bt-test-code-bundles"
  brainstore_reader_url                         = "http://brainstore.internal:4000"
  ai_proxy_url                                  = "https://api.example.com/v1/proxy"
  braintrust_api_url                            = "https://api.example.com"
  internal_observability_enabled                = false
  internal_observability_api_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
  internal_observability_api_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  brainstore_license_key_secret_arn             = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  internal_observability_env_name               = "test"
  internal_observability_region                 = "us5"
  monitoring_telemetry                          = "status,metrics,usage,memprof,traces,logs"
}

run "lambda_only_has_no_service_setup" {
  command = apply
  module {
    source = "./modules/loop-runtime-ecs"
  }
  assert {
    condition     = length(jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions)) == 1 && length(aws_ecs_task_definition.loop_runtime.volume) == 0 && length(aws_eks_access_entry.sandbox_worker_nodes) == 0 && !contains(keys(local.merged_env_vars), "EXO_SANDBOX_SERVICE_DNS_URL")
    error_message = "Lambda-only tasks must retain their container and omit TLS and EKS access."
  }
  assert {
    condition = length(aws_iam_role_policy.sandbox_ca_kms_access) == 0 && !contains(keys(local.merged_env_vars), "LOOP_SANDBOX_CA_KMS_KEY") && length([
      for statement in jsondecode(aws_iam_role_policy.code_bundle_access.policy).Statement : statement
      if contains(statement.Action, "s3:DeleteObject")
    ]) == 0
    error_message = "Without a sandbox CA key, Loop must get no CA key access and no CA object deletion."
  }
}

run "service_uses_tls_private_egress_and_scoped_discovery" {
  command = apply
  module {
    source = "./modules/loop-runtime-ecs"
  }
  variables {
    sandbox_ca_kms_key = {
      arn = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222"
    }
    sandbox_service = {
      endpoint              = "https://nodes.bt-test.sandbox.internal:9400"
      image                 = "public.ecr.aws/braintrust/codex-runtime:test"
      egress_gateway_url    = "http://loop-egress.example.internal:4002"
      client_tls_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:sandbox-client"
      cluster_name          = "bt-test-sandbox"
      kubernetes_api_url    = "https://eks.example.internal"
      kubernetes_ca         = "test-ca"
    }
  }
  assert {
    condition     = local.merged_env_vars.EXO_SANDBOX_SERVICE_IMAGE == var.sandbox_service.image && local.merged_env_vars.LOOP_RUNTIME_SANDBOX_SERVICE_EGRESS_GATEWAY_URL == var.sandbox_service.egress_gateway_url && local.merged_env_vars.LOOP_RUNTIME_SANDBOX_KUBERNETES_API_URL == var.sandbox_service.kubernetes_api_url && local.merged_env_vars.LOOP_RUNTIME_SANDBOX_EKS_CLUSTER == var.sandbox_service.cluster_name && local.merged_env_vars.EXO_SANDBOX_PROVIDER == "sandbox_service" && local.merged_env_vars.LOOP_RUNTIME_SANDBOX_FORWARD_PROXY_LISTEN == "0.0.0.0:4002" && local.merged_env_vars.LOOP_RUNTIME_ENABLE_SANDBOX_ADMIN == "true" && length(aws_iam_role_policy.sandbox) == 0
    error_message = "Service connections must use private discovery and egress with explicit backend selection."
  }
  assert {
    condition     = length(aws_ecs_task_definition.loop_runtime.volume) == 1 && one(local.loop_runtime_container_definition.mountPoints).readOnly && contains(local.loop_runtime_container_definition.dependsOn, { containerName = "sandbox-tls-init", condition = "SUCCESS" }) && local.sandbox_tls_init_containers[0].secrets == [{ name = "TLS_BUNDLE", valueFrom = var.sandbox_service.client_tls_secret_arn }] && !contains(keys(local.merged_env_vars), "TLS_BUNDLE") && contains(jsondecode(aws_iam_role_policy.task_execution_secrets.policy).Statement[0].Resource, var.sandbox_service.client_tls_secret_arn)
    error_message = "The runtime must wait for secret-backed TLS files without storing the TLS bundle in the environment."
  }
  assert {
    condition     = aws_eks_access_entry.sandbox_worker_nodes[0].kubernetes_groups == toset(["braintrust:sandbox-worker-node-readers"]) && aws_eks_access_entry.sandbox_worker_nodes[0].cluster_name == var.sandbox_service.cluster_name && aws_ecs_task_definition.loop_runtime.task_role_arn == aws_eks_access_entry.sandbox_worker_nodes[0].principal_arn
    error_message = "ECS must wait for its scoped Kubernetes node-reader identity."
  }
  assert {
    condition = (
      local.merged_env_vars.LOOP_SANDBOX_CA_KMS_KEY == var.sandbox_ca_kms_key.arn &&
      one(aws_iam_role_policy.sandbox_ca_kms_access).role == aws_iam_role.task.id &&
      one(jsondecode(one(aws_iam_role_policy.sandbox_ca_kms_access).policy).Statement) == {
        Sid      = "AllowUseSandboxCaKey"
        Effect   = "Allow"
        Action   = ["kms:GenerateDataKey", "kms:Decrypt"]
        Resource = var.sandbox_ca_kms_key.arn
        Condition = {
          Null = { "kms:EncryptionContext:braintrust-sandbox-ca" = "false" }
        }
      }
    )
    error_message = "Only the Loop task role may directly use the configured sandbox CA key with its encryption context."
  }
  assert {
    condition = [
      for statement in jsondecode(aws_iam_role_policy.code_bundle_access.policy).Statement : statement.Resource
      if contains(statement.Action, "s3:DeleteObject")
    ] == [["${var.code_bundle_bucket_arn}/exo/sandbox-tls-authorities/*"]]
    error_message = "Loop must only be able to delete CA objects from the code-bundle bucket."
  }
}

run "legacy_backend_can_be_selected_with_fresh_sandboxes" {
  command = apply
  module {
    source = "./modules/loop-runtime-ecs"
  }
  assert {
    condition     = local.merged_env_vars.EXO_SANDBOX_PROVIDER == "aws-lambda-microvm" && length(aws_iam_role_policy.sandbox) == 1 && length(aws_ecs_task_definition.loop_runtime.volume) == 0 && length(aws_eks_access_entry.sandbox_worker_nodes) == 0 && !contains(keys(local.merged_env_vars), "EXO_SANDBOX_SERVICE_DNS_URL")
    error_message = "Selecting the legacy backend must omit service TLS and discovery configuration."
  }
}

# Migration step 3: Loop uses Sandbox Service while the MicroVMs still exist.
# The task role keeps the MicroVM policy so old tasks and a rollback still work.
run "service_keeps_microvm_policy_while_microvms_exist" {
  command = apply
  module {
    source = "./modules/loop-runtime-ecs"
  }
  variables {
    create_sandbox_task_role_policy  = true
    additional_task_role_policy_json = jsonencode({ Version = "2012-10-17", Statement = [{ Sid = "AllowMicroVMLifecycle", Effect = "Allow", Action = "lambda:InvokeFunction", Resource = "*" }] })
    sandbox_service = {
      endpoint              = "https://nodes.bt-test.sandbox.internal:9400"
      image                 = "public.ecr.aws/braintrust/codex-runtime:test"
      egress_gateway_url    = "http://loop-egress.example.internal:4002"
      client_tls_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:sandbox-client"
      cluster_name          = "bt-test-sandbox"
      kubernetes_api_url    = "https://eks.example.internal"
      kubernetes_ca         = "test-ca"
    }
  }
  assert {
    condition     = local.merged_env_vars.EXO_SANDBOX_PROVIDER == "sandbox_service" && length(aws_iam_role_policy.sandbox) == 1 && aws_iam_role_policy.sandbox[0].name == "LoopRuntimeSandbox" && aws_iam_role_policy.sandbox[0].policy == var.additional_task_role_policy_json
    error_message = "The MicroVM task role policy must stay while the MicroVM infrastructure exists, even after Loop switches to Sandbox Service."
  }
}
