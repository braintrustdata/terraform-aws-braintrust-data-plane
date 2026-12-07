mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  brainstore_s3_bucket_arn = "arn:aws:s3:::bt-test-brainstore"
}

run "api_ecs_license" {
  command = plan
  module { source = "./modules/api-ecs" }
  variables {
    function_secret_keys_secret_arn       = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring"
    service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-keyring"
    deployment_name                       = "bt-test"
    kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/test"
    vpc_id                                = "vpc-0123456789abcdef0"
    private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    ecs_cluster_arn                       = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                      = "bt-test"
    braintrust_org_name                   = "test-org"
    database_url_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
    redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    brainstore_hostname                   = "brainstore.example.internal"
    brainstore_port                       = 9000
    response_bucket                       = "bt-test-responses"
    code_bundle_bucket                    = "bt-test-code"
    function_tools_secret_arn             = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
    whitelisted_origins                   = ["https://example.com"]
    outbound_rate_limit_window_minutes    = 1
    outbound_rate_limit_max_requests      = 100
    monitoring_telemetry                  = "true"
    disable_billing_telemetry_aggregation = false
    billing_telemetry_log_level           = "info"
    quarantine_proxy_url                  = ""
    task_role_arn                         = "arn:aws:iam::123456789012:role/api-task"
    task_security_group_id                = "sg-0123456789abcdef0"

    braintrust_api_cpu_autoscaling = {
      target_value       = 70
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_memory_autoscaling = {
      target_value       = 75
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_event_loop_utilization_autoscaling = {
      target_value       = 70
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_event_loop_delay_autoscaling = {
      evaluation_periods = 1
      period             = 60
      cooldown           = 60
      steps              = [{ threshold_ms = 100, scaling_adjustment = 1 }]
    }
    braintrust_api_ingest_cpu_autoscaling = {
      target_value       = 70
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_ingest_memory_autoscaling = {
      target_value       = 75
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_ingest_event_loop_utilization_autoscaling = {
      target_value       = 70
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_ingest_event_loop_delay_autoscaling = {
      evaluation_periods = 1
      period             = 60
      cooldown           = 60
      steps              = [{ threshold_ms = 100, scaling_adjustment = 1 }]
    }
    braintrust_api_background_cpu_autoscaling = {
      target_value       = 70
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_background_memory_autoscaling = {
      target_value       = 75
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_background_event_loop_utilization_autoscaling = {
      target_value       = 70
      scale_in_cooldown  = 60
      scale_out_cooldown = 60
    }
    braintrust_api_background_event_loop_delay_autoscaling = {
      evaluation_periods = 1
      period             = 60
      cooldown           = 60
      steps              = [{ threshold_ms = 100, scaling_adjustment = 1 }]
    }

    brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    brainstore_license_key_kms_key_arn    = "arn:aws:kms:us-east-1:123456789012:key/license"
  }
  assert {
    condition = alltrue([
      for task in [aws_ecs_task_definition.braintrust_api, aws_ecs_task_definition.braintrust_api_ingest, aws_ecs_task_definition.braintrust_api_background] :
      alltrue([for c in jsondecode(task.container_definitions) : !contains([for e in c.environment : e.name], "BRAINSTORE_LICENSE_KEY")]) &&
      one([for c in jsondecode(task.container_definitions) : one([for secret in c.secrets : secret.valueFrom if secret.name == "BRAINSTORE_LICENSE_KEY"]) if c.name == "api"]) == "arn:aws:secretsmanager:us-east-1:123456789012:secret:license:::aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    ])
    error_message = "The license must use a versioned ECS secret without a plaintext environment value."
  }
  assert {
    condition     = strcontains(aws_iam_role_policy.task_execution_secrets.policy, var.brainstore_license_key_secret_arn) && strcontains(aws_iam_role_policy.task_execution_secrets.policy, var.brainstore_license_key_kms_key_arn)
    error_message = "The execution policy must authorize the license secret and its KMS key."
  }

  assert {
    condition = alltrue([
      for task in [aws_ecs_task_definition.braintrust_api, aws_ecs_task_definition.braintrust_api_ingest, aws_ecs_task_definition.braintrust_api_background] :
      one([for s in jsondecode(task.container_definitions)[0].secrets : s.valueFrom if s.name == "FUNCTION_SECRET_KEY"]) == var.function_secret_keys_secret_arn &&
      one([for s in jsondecode(task.container_definitions)[0].secrets : s.valueFrom if s.name == "SERVICE_TOKEN_SECRET_KEY"]) == var.service_token_secret_arn &&
      alltrue([for c in jsondecode(task.container_definitions) : alltrue([for e in c.environment : !contains(["FUNCTION_SECRET_KEY", "SERVICE_TOKEN_SECRET_KEY"], e.name)])])
    ]) && alltrue([for arn in [var.function_tools_secret_arn, var.function_secret_keys_secret_arn, var.service_token_secret_arn] : contains(jsondecode(aws_iam_role_policy.task_execution_secrets.policy).Statement[0].Resource, arn)])
    error_message = "Keyrings must use singular ECS secrets, with access to both keyrings and the legacy secret for rollback."
  }
}

run "gateway_ecs_license" {
  command = plan
  module { source = "./modules/gateway-ecs" }
  variables {
    deployment_name                           = "bt-test"
    kms_key_arn                               = "arn:aws:kms:us-east-1:123456789012:key/test"
    vpc_id                                    = "vpc-0123456789abcdef0"
    private_subnet_ids                        = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    ecs_cluster_arn                           = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                          = "bt-test"
    container_image                           = "123456789012.dkr.ecr.us-east-1.amazonaws.com/gateway:test"
    target_group_arn                          = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/gateway/1234567890123456"
    alb_security_group_id                     = "sg-0123456789abcdef2"
    gateway_http_listener_arn                 = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/gateway/1234567890123456/1234567890123456"
    gateway_url                               = "http://gateway.internal"
    redis_url_secret_arn                      = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id               = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    redis_port                                = 6379
    redis_security_group_id                   = "sg-0123456789abcdef1"
    internal_observability_enabled            = true
    internal_observability_api_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
    internal_observability_env_name           = "test"

    brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    brainstore_license_key_kms_key_arn    = "arn:aws:kms:us-east-1:123456789012:key/license"
  }
  assert {
    condition     = alltrue([for c in jsondecode(aws_ecs_task_definition.gateway.container_definitions) : !contains([for e in c.environment : e.name], "BRAINSTORE_LICENSE_KEY")]) && one([for c in jsondecode(aws_ecs_task_definition.gateway.container_definitions) : one([for secret in c.secrets : secret.valueFrom if secret.name == "BRAINSTORE_LICENSE_KEY"]) if c.name == "gateway"]) == "arn:aws:secretsmanager:us-east-1:123456789012:secret:license:::aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    error_message = "The license must use a versioned ECS secret without a plaintext environment value."
  }
  assert {
    condition     = strcontains(aws_iam_role_policy.task_execution_secrets.policy, var.brainstore_license_key_secret_arn) && strcontains(aws_iam_role_policy.task_execution_secrets.policy, var.brainstore_license_key_kms_key_arn)
    error_message = "The execution policy must authorize the license secret and its KMS key."
  }
}

run "loop_runtime_ecs_license" {
  command = plan
  module { source = "./modules/loop-runtime-ecs" }
  variables {
    function_secret_keys_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring"
    service_token_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-keyring"
    deployment_name                           = "bt-test"
    kms_key_arn                               = "arn:aws:kms:us-east-1:123456789012:key/test"
    vpc_id                                    = "vpc-0123456789abcdef0"
    private_subnet_ids                        = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
    ecs_cluster_arn                           = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                          = "bt-test"
    container_image                           = "123456789012.dkr.ecr.us-east-1.amazonaws.com/loop-runtime:test"
    target_group_arn                          = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/loop-runtime/1234567890123456"
    alb_security_group_id                     = "sg-0123456789abcdef2"
    loop_runtime_http_listener_arn            = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/loop-runtime/1234567890123456/1234567890123456"
    database_url_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
    redis_url_secret_arn                      = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id               = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_tools_secret_arn                 = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
    brainstore_s3_bucket_name                 = "bt-test-brainstore"
    brainstore_s3_bucket_arn                  = "arn:aws:s3:::bt-test-brainstore"
    code_bundle_bucket                        = "bt-test-code"
    code_bundle_bucket_arn                    = "arn:aws:s3:::bt-test-code"
    brainstore_reader_url                     = "http://brainstore.example.internal:9000"
    ai_proxy_url                              = "https://api.example.com/v1/proxy"
    braintrust_api_url                        = "https://api.example.com"
    internal_observability_enabled            = true
    internal_observability_api_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:datadog"
    internal_observability_env_name           = "test"

    sandbox_egress_gateway_target_group_arns = { "Loop Sandbox Egress Gateway" = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/loop-egress/1234567890123456" }

    brainstore_license_key_secret_arn     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    brainstore_license_key_secret_version = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    brainstore_license_key_kms_key_arn    = "arn:aws:kms:us-east-1:123456789012:key/license"
  }
  assert {
    condition     = alltrue([for c in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions) : !contains([for e in c.environment : e.name], "BRAINSTORE_LICENSE_KEY")]) && one([for c in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions) : one([for secret in c.secrets : secret.valueFrom if secret.name == "BRAINSTORE_LICENSE_KEY"]) if c.name == "loop-runtime"]) == "arn:aws:secretsmanager:us-east-1:123456789012:secret:license:::aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    error_message = "The license must use a versioned ECS secret without a plaintext environment value."
  }
  assert {
    condition     = strcontains(aws_iam_role_policy.task_execution_secrets.policy, var.brainstore_license_key_secret_arn) && strcontains(aws_iam_role_policy.task_execution_secrets.policy, var.brainstore_license_key_kms_key_arn)
    error_message = "The execution policy must authorize the license secret and its KMS key."
  }

  assert {
    condition = alltrue([
      for task in [aws_ecs_task_definition.loop_runtime] :
      one([for s in jsondecode(task.container_definitions)[0].secrets : s.valueFrom if s.name == "FUNCTION_SECRET_KEY"]) == var.function_secret_keys_secret_arn &&
      one([for s in jsondecode(task.container_definitions)[0].secrets : s.valueFrom if s.name == "SERVICE_TOKEN_SECRET_KEY"]) == var.service_token_secret_arn &&
      alltrue([for c in jsondecode(task.container_definitions) : alltrue([for e in c.environment : !contains(["FUNCTION_SECRET_KEY", "SERVICE_TOKEN_SECRET_KEY"], e.name)])])
    ]) && alltrue([for arn in [var.function_tools_secret_arn, var.function_secret_keys_secret_arn, var.service_token_secret_arn] : contains(jsondecode(aws_iam_role_policy.task_execution_secrets.policy).Statement[0].Resource, arn)])
    error_message = "Keyrings must use singular ECS secrets, with access to both keyrings and the legacy secret for rollback."
  }
}
