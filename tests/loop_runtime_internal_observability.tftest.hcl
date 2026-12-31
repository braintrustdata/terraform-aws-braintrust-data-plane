mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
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
  internal_observability_enabled                = true
  internal_observability_api_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
  internal_observability_api_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  brainstore_license_key_secret_arn             = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  internal_observability_env_name               = "test"
  internal_observability_region                 = "us5"
  monitoring_telemetry                          = "status,metrics,usage,memprof,traces,logs"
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

run "full_pulse_skips_datadog_agent_telemetry" {
  command = plan

  module {
    source = "./modules/loop-runtime-ecs"
  }

  variables {
    extra_env_vars = { BRAINSTORE_OTLP_HTTP_ENDPOINT = "http://collector.example.internal:4318" }
  }

  assert {
    condition = (
      [for env in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions)[0].environment : env if startswith(env.name, "BRAINSTORE_OTLP_")] == [{ name = "BRAINSTORE_OTLP_HTTP_ENDPOINT", value = "" }, { name = "BRAINSTORE_OTLP_TELEMETRY", value = "metrics,traces" }] &&
      jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions)[0].logConfiguration.logDriver == "awslogs" &&
      [for container in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions) : container.name] == ["loop-runtime", "sandbox-tls-init", "datadog-agent"]
    )
    error_message = "With full Pulse, Loop must disable OTLP and FireLens but keep the Datadog agent."
  }
  assert {
    condition = one([
      for container in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions) :
      one([for secret in container.secrets : secret.valueFrom if secret.name == "DD_API_KEY"])
      if container.name == "datadog-agent"
    ]) == "${var.internal_observability_api_key_secret_arn}:::aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    error_message = "The Datadog agent must use the specified secret version."
  }

}

run "rotated_key_updates_agent_and_log_router" {
  command = plan

  module {
    source = "./modules/loop-runtime-ecs"
  }

  variables {
    internal_observability_api_key_secret_version = "ffffffff-bbbb-cccc-dddd-eeeeeeeeeeee"
    monitoring_telemetry                          = "status,metrics,usage"
  }

  assert {
    condition = one([
      for container in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions) :
      one([for secret in container.secrets : secret.valueFrom if secret.name == "DD_API_KEY"])
      if container.name == "datadog-agent"
    ]) == "${var.internal_observability_api_key_secret_arn}:::ffffffff-bbbb-cccc-dddd-eeeeeeeeeeee"
    error_message = "The task definition must reference the rotated key for the Datadog agent."
  }

  assert {
    condition = one([
      for container in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions) :
      one([for option in container.logConfiguration.secretOptions : option.valueFrom if option.name == "apikey"])
      if container.name == "loop-runtime"
    ]) == "${var.internal_observability_api_key_secret_arn}:::ffffffff-bbbb-cccc-dddd-eeeeeeeeeeee"
    error_message = "The task definition must reference the rotated key for FireLens logs."
  }
}

run "without_agent_runs_no_datadog_sidecars" {
  command = plan

  module {
    source = "./modules/loop-runtime-ecs"
  }

  variables {
    internal_observability_agent_enabled = false
  }

  assert {
    condition = (
      [for container in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions) : container.name] == ["loop-runtime", "sandbox-tls-init"] &&
      jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions)[0].logConfiguration.logDriver == "awslogs" &&
      length([for env in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions)[0].environment : env if startswith(env.name, "BRAINSTORE_OTLP_") || env.name == "BRAINSTORE_STATSD_ENDPOINT"]) == 0
    )
    error_message = "Without the agent and with full Pulse, Loop must run no Datadog sidecars and set no local agent endpoints."
  }
}
