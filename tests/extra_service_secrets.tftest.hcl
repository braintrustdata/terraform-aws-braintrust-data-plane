mock_provider "aws" {
  source = "./tests/mocks/aws"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}

mock_provider "random" {}

mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code   = 200
      response_body = "lambda/BrainstorePoolDeployment/versions/a1b2c3d4e5f6.zip"
    }
  }
}

run "loop_injects_extra_secrets" {
  command = plan
  module { source = "./modules/loop-runtime-ecs" }

  variables {
    deployment_name                          = "bt-test"
    kms_key_arn                              = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
    vpc_id                                   = "vpc-11111111111111111"
    private_subnet_ids                       = ["subnet-11111111111111111", "subnet-22222222222222222"]
    ecs_cluster_arn                          = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                         = "bt-test"
    container_image                          = "public.ecr.aws/braintrust/loop-runtime:test"
    target_group_arn                         = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop/1111111111111111"
    alb_security_group_id                    = "sg-11111111111111111"
    loop_runtime_http_listener_arn           = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-test-loop/1111111111111111/1111111111111111"
    sandbox_egress_gateway_target_group_arns = { "Loop Sandbox Egress Gateway" = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop-egress/2222222222222222" }
    database_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
    redis_url_secret_arn                     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id              = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_tools_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
    brainstore_s3_bucket_name                = "bt-test-brainstore"
    brainstore_s3_bucket_arn                 = "arn:aws:s3:::bt-test-brainstore"
    code_bundle_bucket                       = "bt-test-code-bundles"
    code_bundle_bucket_arn                   = "arn:aws:s3:::bt-test-code-bundles"
    brainstore_reader_url                    = "http://brainstore.internal:4000"
    ai_proxy_url                             = "https://api.example.com/v1/proxy"
    braintrust_api_url                       = "https://api.example.com"
    brainstore_license_key_secret_arn        = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    extra_secrets = [{
      name      = "LOOP_EXTRA_TOKEN"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:loop-extra-AbCdEf:token::01234567-89ab-cdef-0123-456789abcdef"
    }]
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
    condition = one([
      for secret in jsondecode(aws_ecs_task_definition.loop_runtime.container_definitions)[0].secrets :
      secret if secret.name == "LOOP_EXTRA_TOKEN"
    ]).valueFrom == "arn:aws:secretsmanager:us-east-1:123456789012:secret:loop-extra-AbCdEf:token::01234567-89ab-cdef-0123-456789abcdef"
    error_message = "Loop must inject the extra secret, including its JSON key and version, into the container."
  }

  assert {
    condition = (
      contains(jsondecode(aws_iam_role_policy.task_execution_secrets.policy).Statement[0].Resource, "arn:aws:secretsmanager:us-east-1:123456789012:secret:loop-extra-AbCdEf")
      && !strcontains(aws_iam_role_policy.task_execution_secrets.policy, "loop-extra-AbCdEf:token")
    )
    error_message = "The Loop execution role must be granted the secret ARN with the JSON key and version stripped."
  }
}

run "loop_rejects_owned_secret_name" {
  command = plan
  module { source = "./modules/loop-runtime-ecs" }

  variables {
    deployment_name                          = "bt-test"
    kms_key_arn                              = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
    vpc_id                                   = "vpc-11111111111111111"
    private_subnet_ids                       = ["subnet-11111111111111111", "subnet-22222222222222222"]
    ecs_cluster_arn                          = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                         = "bt-test"
    container_image                          = "public.ecr.aws/braintrust/loop-runtime:test"
    target_group_arn                         = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop/1111111111111111"
    alb_security_group_id                    = "sg-11111111111111111"
    loop_runtime_http_listener_arn           = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-test-loop/1111111111111111/1111111111111111"
    sandbox_egress_gateway_target_group_arns = { "Loop Sandbox Egress Gateway" = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop-egress/2222222222222222" }
    database_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
    redis_url_secret_arn                     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id              = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_tools_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
    brainstore_s3_bucket_name                = "bt-test-brainstore"
    brainstore_s3_bucket_arn                 = "arn:aws:s3:::bt-test-brainstore"
    code_bundle_bucket                       = "bt-test-code-bundles"
    code_bundle_bucket_arn                   = "arn:aws:s3:::bt-test-code-bundles"
    brainstore_reader_url                    = "http://brainstore.internal:4000"
    ai_proxy_url                             = "https://api.example.com/v1/proxy"
    braintrust_api_url                       = "https://api.example.com"
    brainstore_license_key_secret_arn        = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    extra_secrets = [{
      name      = "FUNCTION_SECRET_KEY"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:loop-extra-AbCdEf"
    }]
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

  expect_failures = [var.extra_secrets]
}

run "brainstore_ec2_parses_extra_secrets" {
  command = plan
  module { source = "./modules/brainstore-ec2" }

  variables {
    deployment_name                       = "bt-test"
    license_key_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    license_key_secret_version            = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    kms_key_arn                           = null
    vpc_id                                = "vpc-12345678"
    private_subnet_ids                    = ["subnet-12345678"]
    database_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-test"
    database_host                         = "database.example.com"
    database_port                         = "5432"
    redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-redis-url"
    redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:token-test"
    braintrust_api_url                    = "http://api.example.internal:8000"
    ai_proxy_url_ssm_parameter            = "/bt-test/ai-proxy-url"
    brainstore_s3_bucket_arn              = "arn:aws:s3:::test-brainstore"
    lambda_responses_s3_bucket_arn        = "arn:aws:s3:::test-responses"
    code_bundle_s3_bucket_arn             = "arn:aws:s3:::test-code"
    instance_profile_arn                  = "arn:aws:iam::123456789012:instance-profile/bt-test-brainstore"
    brainstore_instance_security_group_id = "sg-12345678"
    writer_instance_count                 = 1
    fast_reader_instance_count            = 1
    automation_writer_instance_count      = 1
    extra_secrets = [
      {
        name      = "EXAMPLE_SDK_KEY"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf:sdk-key::"
      },
      {
        name      = "WHOLE_SECRET"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:whole-AbCdEf:::01234567-89ab-cdef-0123-456789abcdef"
      },
      {
        name      = "PREVIOUS_KEY"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf:key:AWSPREVIOUS:"
      },
      {
        name      = "CURRENT_SECRET"
        valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf"
      },
    ]
  }

  assert {
    condition = local.extra_secret_fetches == [
      {
        name          = "EXAMPLE_SDK_KEY"
        secret_id     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf"
        json_key      = "sdk-key"
        version_stage = ""
        version_id    = ""
      },
      {
        name          = "WHOLE_SECRET"
        secret_id     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:whole-AbCdEf"
        json_key      = ""
        version_stage = ""
        version_id    = "01234567-89ab-cdef-0123-456789abcdef"
      },
      {
        name          = "PREVIOUS_KEY"
        secret_id     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf"
        json_key      = "key"
        version_stage = "AWSPREVIOUS"
        version_id    = ""
      },
      {
        name          = "CURRENT_SECRET"
        secret_id     = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf"
        json_key      = ""
        version_stage = ""
        version_id    = ""
      },
    ]
    error_message = "Brainstore EC2 must split each valueFrom into the secret ARN, JSON key, version stage, and version ID."
  }
}

run "brainstore_ec2_rejects_owned_secret_name" {
  command = plan
  module { source = "./modules/brainstore-ec2" }

  variables {
    deployment_name                       = "bt-test"
    license_key_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    license_key_secret_version            = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    kms_key_arn                           = null
    vpc_id                                = "vpc-12345678"
    private_subnet_ids                    = ["subnet-12345678"]
    database_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-test"
    database_host                         = "database.example.com"
    database_port                         = "5432"
    redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-redis-url"
    redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:token-test"
    braintrust_api_url                    = "http://api.example.internal:8000"
    ai_proxy_url_ssm_parameter            = "/bt-test/ai-proxy-url"
    brainstore_s3_bucket_arn              = "arn:aws:s3:::test-brainstore"
    lambda_responses_s3_bucket_arn        = "arn:aws:s3:::test-responses"
    code_bundle_s3_bucket_arn             = "arn:aws:s3:::test-code"
    instance_profile_arn                  = "arn:aws:iam::123456789012:instance-profile/bt-test-brainstore"
    brainstore_instance_security_group_id = "sg-12345678"
    writer_instance_count                 = 0
    fast_reader_instance_count            = 0
    extra_secrets = [{
      name      = "BRAINSTORE_REDIS_URI"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf"
    }]
  }

  expect_failures = [var.extra_secrets]
}

run "pools_inject_extra_secrets" {
  command = plan
  module { source = "./modules/brainstore-pools" }

  variables {
    deployment_name                       = "bt-test"
    kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
    vpc_id                                = "vpc-11111111111111111"
    private_subnet_ids                    = ["subnet-11111111111111111", "subnet-22222222222222222", "subnet-33333333333333333"]
    brainstore_instance_security_group_id = "sg-brainstore"
    authorized_security_groups            = { "API" = "sg-api" }
    brainstore_version                    = "v2.24.0"
    braintrust_api_url                    = "http://api.internal"
    monitoring_telemetry                  = "status"
    brainstore_s3_bucket_arn              = "arn:aws:s3:::bt-test-brainstore"
    lambda_responses_s3_bucket_arn        = "arn:aws:s3:::bt-test-lambda-responses"
    code_bundle_s3_bucket_arn             = "arn:aws:s3:::bt-test-code-bundles"
    locks_s3_path                         = "/brainstore/locks"
    brainstore_iam_role_name              = "bt-test-brainstore"
    brainstore_iam_role_arn               = "arn:aws:iam::123456789012:role/bt-test-brainstore"
    database_url_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-url"
    database_url_secret_version_id        = "99999999-8888-7777-6666-555555555555"
    redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring"
    service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-token-keyring"
    license_key_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    license_key_secret_version            = "11111111-2222-3333-4444-555555555555"
    version_tag                           = "v2.27.0"
    lambda_security_group_id              = "sg-lambda"
    database_migration_id                 = "migration-1"
    postgres_username                     = "postgres"
    postgres_password                     = "test-password"
    postgres_host                         = "db.internal"
    postgres_port                         = 5432
    service_token_secret_key              = "test-service-token"
    extra_secrets = [{
      name      = "EXAMPLE_SDK_KEY"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf:sdk-key::"
    }]
  }

  assert {
    condition = alltrue([
      for task in aws_ecs_task_definition.brainstore_reader :
      one([
        for secret in jsondecode(task.container_definitions)[0].secrets : secret if secret.name == "EXAMPLE_SDK_KEY"
      ]).valueFrom == "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf:sdk-key::"
    ])
    error_message = "Every dedicated pool reader must inject the extra secret."
  }

  assert {
    condition = (
      contains(jsondecode(aws_iam_role_policy.task_execution_secrets.policy).Statement[0].Resource, "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf")
      && !strcontains(aws_iam_role_policy.task_execution_secrets.policy, "example-AbCdEf:sdk-key")
    )
    error_message = "The pool execution role must be granted the secret ARN with the JSON key stripped."
  }
}

run "brainstore_role_can_read_extra_secrets" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    deployment_name = "bt-test"
    region          = "us-east-1"
    account_id      = "123456789012"
    iam_owner       = "customer"
    brainstore_extra_secrets = [{
      name      = "EXAMPLE_SDK_KEY"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf:sdk-key::"
    }]
  }

  assert {
    condition = (
      contains(flatten([
        for statement in jsondecode(aws_iam_role_policy.brainstore_secrets_access[0].policy).Statement :
        statement.Resource if statement.Sid == "AllowReadCallerSecrets"
      ]), "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf")
      && !strcontains(aws_iam_role_policy.brainstore_secrets_access[0].policy, "example-AbCdEf:sdk-key")
    )
    error_message = "The Brainstore role must be granted GetSecretValue on the secret ARN with the JSON key stripped."
  }

  assert {
    condition     = jsonencode(output.policy_inputs.brainstore_extra_secret_arns) == "[\"arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf\"]"
    error_message = "A set brainstore_extra_secrets list must be part of the IAM config hash."
  }
}

run "external_eks_excludes_customer_brainstore_secret_grants" {
  command = plan
  module { source = "./modules/iam" }
  variables {
    deployment_name                  = "bt-test"
    region                           = "us-east-1"
    account_id                       = "123456789012"
    iam_owner                        = "customer"
    use_deployment_mode_external_eks = true
    enable_eks_pod_identity          = true
    brainstore_extra_secrets = [{
      name      = "EXAMPLE_SDK_KEY"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf"
    }]
  }
  assert {
    condition     = !strcontains(aws_iam_role_policy.brainstore_secrets_access[0].policy, "example-AbCdEf")
    error_message = "External EKS must not grant access to EC2-only extra secrets."
  }
  assert {
    condition     = !contains(keys(output.policy_inputs), "brainstore_extra_secret_arns")
    error_message = "External EKS must leave EC2-only extra secrets out of the IAM inputs hash."
  }
}

run "external_eks_excludes_braintrust_brainstore_secret_grants" {
  command = plan
  module { source = "./modules/iam" }
  variables {
    deployment_name                  = "bt-test"
    region                           = "us-east-1"
    account_id                       = "123456789012"
    iam_owner                        = "braintrust"
    use_deployment_mode_external_eks = true
    enable_eks_pod_identity          = true
    brainstore_extra_secrets = [{
      name      = "EXAMPLE_SDK_KEY"
      valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:example-AbCdEf"
    }]
    created_resources = {
      kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000001"
      database_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseSecret-AbCdEf"
      database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/DatabaseUrl-AbCdEf"
      function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/FunctionToolsSecret-AbCdEf"
      redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/RedisUrl-AbCdEf"
      brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/brainstore/license-key-AbCdEf"
      brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore-0"
      code_bundle_s3_bucket_arn         = "arn:aws:s3:::bt-test-code-bundles-0"
      lambda_responses_s3_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses-0"
      quarantine_vpc_id                 = "vpc-0000000000000000a"
    }
  }
  assert {
    condition     = !strcontains(aws_iam_role_policy.brainstore_secrets_access[0].policy, "example-AbCdEf")
    error_message = "External EKS must not grant access to EC2-only extra secrets."
  }
}
