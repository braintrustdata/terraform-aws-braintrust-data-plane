# Plan-mode smoke tests for the module-owned vs. caller-provided (external)
# code bundle S3 bucket modes.

mock_provider "aws" {
  source = "./tests/mocks/aws"
}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

variables {
  braintrust_org_name    = "test-org"
  primary_org_name       = "test-org"
  deployment_name        = "bt-test"
  brainstore_license_key = "test-license"
}

# Module-owned mode is the default and must stay that way for existing stacks.
run "module_owned_is_default" {
  command = plan

  assert {
    condition     = var.create_code_bundle_s3_bucket == true
    error_message = "create_code_bundle_s3_bucket must default to true (module-owned bucket)"
  }

  assert {
    condition     = var.existing_code_bundle_s3_bucket_arn == null
    error_message = "existing_code_bundle_s3_bucket_arn must default to null"
  }

  assert {
    condition     = length(data.aws_s3_bucket.existing_code_bundle) == 0
    error_message = "A module-owned bucket must not be read back during plan."
  }
}

# External mode: no bucket is created and identity is derived from the ARN.
run "external_bucket_mode_plans" {
  command = plan

  variables {
    create_code_bundle_s3_bucket       = false
    existing_code_bundle_s3_bucket_arn = "arn:aws:s3:::external-code-bundle-bucket"
  }

  assert {
    condition     = output.code_bundle_s3_bucket_name == "external-code-bundle-bucket"
    error_message = "external code bundle bucket name must be derived from the provided ARN"
  }

  assert {
    condition     = data.aws_s3_bucket.existing_code_bundle[0].bucket_region == data.aws_region.current.region
    error_message = "The plan must accept a caller bucket in the deployment region."
  }
}

# External mode with a KMS key plans (the key is granted to the API, Brainstore,
# and Loop runtime roles).
run "external_bucket_mode_with_kms_plans" {
  command = plan

  variables {
    create_code_bundle_s3_bucket               = false
    existing_code_bundle_s3_bucket_arn         = "arn:aws:s3:::external-code-bundle-bucket"
    existing_code_bundle_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
  }

  assert {
    condition     = output.code_bundle_s3_bucket_name == "external-code-bundle-bucket"
    error_message = "external code bundle bucket name must be derived from the provided ARN"
  }
}

run "rejects_kms_key_without_arn" {
  command = plan

  variables {
    existing_code_bundle_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
  }

  expect_failures = [var.existing_code_bundle_s3_bucket_kms_key_arn]
}

run "rejects_missing_arn_when_not_created" {
  command = plan

  variables {
    create_code_bundle_s3_bucket = false
  }

  expect_failures = [var.existing_code_bundle_s3_bucket_arn]
}

run "rejects_arn_when_created" {
  command = plan

  variables {
    existing_code_bundle_s3_bucket_arn = "arn:aws:s3:::external-code-bundle-bucket"
  }

  expect_failures = [var.existing_code_bundle_s3_bucket_arn]
}

run "rejects_non_bucket_arn" {
  command = plan

  variables {
    create_code_bundle_s3_bucket       = false
    existing_code_bundle_s3_bucket_arn = "external-code-bundle-bucket"
  }

  expect_failures = [var.existing_code_bundle_s3_bucket_arn]
}

run "rejects_malformed_kms_key_arn" {
  command = plan

  variables {
    create_code_bundle_s3_bucket               = false
    existing_code_bundle_s3_bucket_arn         = "arn:aws:s3:::external-code-bundle-bucket"
    existing_code_bundle_s3_bucket_kms_key_arn = "alias/external-code-bundle"
  }

  expect_failures = [var.existing_code_bundle_s3_bucket_kms_key_arn]
}

run "rejects_empty_kms_key" {
  command = plan

  variables {
    create_code_bundle_s3_bucket               = false
    existing_code_bundle_s3_bucket_arn         = "arn:aws:s3:::external-code-bundle-bucket"
    existing_code_bundle_s3_bucket_kms_key_arn = ""
  }

  expect_failures = [var.existing_code_bundle_s3_bucket_kms_key_arn]
}

run "rejects_code_bundle_cors_origins_for_external_bucket" {
  command = plan

  variables {
    create_code_bundle_s3_bucket              = false
    existing_code_bundle_s3_bucket_arn        = "arn:aws:s3:::external-code-bundle-bucket"
    s3_code_bundle_additional_allowed_origins = ["https://example.com"]
  }

  expect_failures = [var.s3_code_bundle_additional_allowed_origins]
}

run "rejects_code_bundle_bucket_in_another_region" {
  command = plan

  variables {
    create_code_bundle_s3_bucket       = false
    existing_code_bundle_s3_bucket_arn = "arn:aws:s3:::external-code-bundle-bucket"
  }

  override_data {
    target = data.aws_s3_bucket.existing_code_bundle
    values = {
      bucket_region = "us-west-2"
    }
  }

  expect_failures = [terraform_data.existing_code_bundle_bucket_region]
}

run "allows_shared_cors_origins_for_external_bucket" {
  command = plan

  variables {
    create_code_bundle_s3_bucket       = false
    existing_code_bundle_s3_bucket_arn = "arn:aws:s3:::external-code-bundle-bucket"
    s3_additional_allowed_origins      = ["https://example.com"]
  }
}

# A root plan can't see child resources, so the runs below plan each module
# directly. The code bundle bucket and its KMS key must be in the deployment region.

run "storage_leaves_external_bucket_alone" {
  command = plan
  module { source = "./modules/storage" }

  variables {
    create_code_bundle_s3_bucket       = false
    existing_code_bundle_s3_bucket_arn = "arn:aws:s3:::external-code-bundle-bucket"
    enable_s3_bucket_abac              = true
  }

  assert {
    condition = sum([
      length(aws_s3_bucket.code_bundle_bucket),
      length(aws_s3_bucket_abac.code_bundle_bucket),
      length(aws_s3_bucket_server_side_encryption_configuration.code_bundle_bucket),
      length(aws_s3_bucket_versioning.code_bundle_bucket),
      length(aws_s3_bucket_cors_configuration.code_bundle_bucket),
      length(aws_s3_bucket_lifecycle_configuration.code_bundle_bucket),
      length(aws_s3_bucket_public_access_block.code_bundle_bucket),
      length(aws_s3_bucket_policy.code_bundle_bucket),
    ]) == 0
    error_message = "The module must not create or configure a caller-provided code bundle bucket."
  }

  assert {
    condition     = output.code_bundle_bucket_id == "external-code-bundle-bucket" && output.code_bundle_bucket_arn == var.existing_code_bundle_s3_bucket_arn
    error_message = "Storage outputs must pass through the caller-provided bucket."
  }
}

run "iam_grants_external_key" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
    created_resources = {
      kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
      database_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database"
      database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database-url"
      function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
      redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
      brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
      brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore"
      code_bundle_s3_bucket_arn         = "arn:aws:s3:::external-code-bundle-bucket"
      lambda_responses_s3_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses"
    }
    brainstore_deployment_log_group_arn        = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
    brainstore_asg_names                       = ["bt-test-brainstore-reader-123"]
    existing_code_bundle_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222"
  }

  assert {
    condition = alltrue([
      for policy in [aws_iam_policy.api_handler[0].policy, aws_iam_role_policy.brainstore_kms_policy[0].policy] :
      anytrue([
        for s in jsondecode(policy).Statement :
        can(s.Resource) && contains(flatten([s.Resource]), var.existing_code_bundle_s3_bucket_kms_key_arn) && contains(flatten([s.Resource]), var.created_resources.kms_key_arn)
      ])
    ])
    error_message = "The API and Brainstore roles must be able to use the external code bundle key as well as the managed key."
  }
}

run "loop_runtime_grants_external_key_in_deployment_region" {
  command = plan
  module { source = "./modules/loop-runtime-ecs" }

  variables {
    kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
    code_bundle_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222"
    brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    vpc_id                            = "vpc-11111111111111111"
    private_subnet_ids                = ["subnet-11111111111111111", "subnet-22222222222222222"]
    ecs_cluster_arn                   = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                  = "bt-test"
    container_image                   = "public.ecr.aws/braintrust/loop-runtime:test"
    target_group_arn                  = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop/1111111111111111"
    alb_security_group_id             = "sg-11111111111111111"
    loop_runtime_http_listener_arn    = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-test-loop/1111111111111111/1111111111111111"
    database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
    redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id       = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
    brainstore_s3_bucket_name         = "bt-test-brainstore"
    brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore"
    code_bundle_bucket                = "external-code-bundle-bucket"
    code_bundle_bucket_arn            = "arn:aws:s3:::external-code-bundle-bucket"
    brainstore_reader_url             = "http://brainstore.internal:4000"
    ai_proxy_url                      = "https://api.example.com/v1/proxy"
    braintrust_api_url                = "https://api.example.com"

    sandbox_egress_gateway_target_group_arns = {
      sandbox = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop-egress/2222222222222222"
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
    condition = jsondecode(aws_iam_role_policy.kms_access.policy).Statement == [
      {
        Sid       = "AllowKMSUseForS3"
        Effect    = "Allow"
        Action    = ["kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
        Resource  = [var.kms_key_arn, var.code_bundle_s3_bucket_kms_key_arn]
        Condition = { StringEquals = { "kms:ViaService" = "s3.us-east-1.amazonaws.com" } }
      },
    ]
    error_message = "Loop must grant the external key through S3 in the deployment region, beside the managed key."
  }
}

run "loop_runtime_rejects_key_in_another_region" {
  command = plan
  module { source = "./modules/loop-runtime-ecs" }

  variables {
    kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"
    code_bundle_s3_bucket_kms_key_arn = "arn:aws:kms:us-west-2:123456789012:key/22222222-2222-2222-2222-222222222222"
    brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
    vpc_id                            = "vpc-11111111111111111"
    private_subnet_ids                = ["subnet-11111111111111111", "subnet-22222222222222222"]
    ecs_cluster_arn                   = "arn:aws:ecs:us-east-1:123456789012:cluster/bt-test"
    ecs_cluster_name                  = "bt-test"
    container_image                   = "public.ecr.aws/braintrust/loop-runtime:test"
    target_group_arn                  = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop/1111111111111111"
    alb_security_group_id             = "sg-11111111111111111"
    loop_runtime_http_listener_arn    = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-test-loop/1111111111111111/1111111111111111"
    database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database"
    redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_url_secret_version_id       = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
    brainstore_s3_bucket_name         = "bt-test-brainstore"
    brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore"
    code_bundle_bucket                = "external-code-bundle-bucket"
    code_bundle_bucket_arn            = "arn:aws:s3:::external-code-bundle-bucket"
    brainstore_reader_url             = "http://brainstore.internal:4000"
    ai_proxy_url                      = "https://api.example.com/v1/proxy"
    braintrust_api_url                = "https://api.example.com"
    sandbox_egress_gateway_target_group_arns = {
      sandbox = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-test-loop-egress/2222222222222222"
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

  expect_failures = [aws_iam_role_policy.kms_access]
}

run "automation_cron_grants_external_key_in_deployment_region" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
    created_resources = {
      kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
      database_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database"
      database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database-url"
      function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
      redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
      brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
      brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore"
      code_bundle_s3_bucket_arn         = "arn:aws:s3:::external-code-bundle-bucket"
      lambda_responses_s3_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses"
    }
    brainstore_deployment_log_group_arn        = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
    brainstore_asg_names                       = ["bt-test-brainstore-reader-123"]
    existing_code_bundle_s3_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/22222222-2222-2222-2222-222222222222"
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.automation_cron_topic_map_report_read[0].policy).Statement : s
      if startswith(s.Sid, "AllowKMSDecrypt")
      ] == [
      {
        Sid       = "AllowKMSDecryptTopicMapReports"
        Action    = ["kms:Decrypt"]
        Effect    = "Allow"
        Resource  = [var.created_resources.kms_key_arn, var.existing_code_bundle_s3_bucket_kms_key_arn]
        Condition = { StringEquals = { "kms:ViaService" = "s3.us-east-1.amazonaws.com" } }
      },
    ]
    error_message = "AutomationCron must decrypt the external key through S3 in the deployment region."
  }
}

run "automation_cron_rejects_key_in_another_region" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    region     = "us-east-1"
    account_id = "123456789012"
    created_resources = {
      kms_key_arn                       = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
      database_secret_arn               = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database"
      database_url_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-database-url"
      function_tools_secret_arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-tools"
      redis_url_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
      brainstore_license_key_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
      brainstore_s3_bucket_arn          = "arn:aws:s3:::bt-test-brainstore"
      code_bundle_s3_bucket_arn         = "arn:aws:s3:::external-code-bundle-bucket"
      lambda_responses_s3_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses"
    }
    brainstore_deployment_log_group_arn        = "arn:aws:logs:us-east-1:123456789012:log-group:/braintrust/bt-test/bt-test-BrainstoreDeployment"
    brainstore_asg_names                       = ["bt-test-brainstore-reader-123"]
    existing_code_bundle_s3_bucket_kms_key_arn = "arn:aws:kms:us-west-2:123456789012:key/22222222-2222-2222-2222-222222222222"
  }

  expect_failures = [var.existing_code_bundle_s3_bucket_kms_key_arn]
}

run "customer_iam_grants_external_bucket" {
  command = plan
  module { source = "./modules/iam" }

  variables {
    iam_owner                          = "customer"
    region                             = "us-east-1"
    account_id                         = "123456789012"
    deployment_name                    = "bt-test"
    existing_code_bundle_s3_bucket_arn = "arn:aws:s3:::external-code-bundle-bucket"
  }

  assert {
    condition = (
      contains(flatten([for s in jsondecode(aws_iam_policy.api_handler[0].policy).Statement : try(s.Resource, [])]), "arn:aws:s3:::external-code-bundle-bucket") &&
      contains(flatten([for s in jsondecode(aws_iam_role_policy.brainstore_s3_access[0].policy).Statement : try(s.Resource, [])]), "arn:aws:s3:::external-code-bundle-bucket") &&
      contains(flatten([for s in jsondecode(aws_iam_role_policy.automation_cron_topic_map_report_read[0].policy).Statement : try(s.Resource, [])]), "arn:aws:s3:::external-code-bundle-bucket/bundles/topic_maps/*/*.report.json") &&
      !strcontains(aws_iam_policy.api_handler[0].policy, "bt-test-code-bundles-")
    )
    error_message = "Customer-owned IAM must grant the caller code bundle bucket, not the module bucket prefix."
  }
}
