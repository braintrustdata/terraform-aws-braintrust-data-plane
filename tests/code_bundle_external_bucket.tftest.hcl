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

# A root plan can't see child resources, so the AutomationCron runs plan
# modules/services directly.
run "automation_cron_decrypts_with_managed_key_only" {
  command = plan
  module { source = "./modules/services" }

  variables {
    braintrust_org_name         = "bt-test-org"
    vpc_id                      = "vpc-12345678"
    service_subnet_ids          = ["subnet-11111111", "subnet-22222222"]
    postgres_username           = "bt"
    postgres_password           = "bt-password"
    postgres_host               = "db.example.internal"
    use_redis_replication_group = false
    redis_host                  = "redis.example.internal"
    redis_port                  = "6379"
    whitelisted_origins         = ["https://example.com"]
    kms_key_arn                 = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    code_bundle_bucket_arn      = "arn:aws:s3:::bt-test-code-bundles"
    lambda_responses_bucket_arn = "arn:aws:s3:::bt-test-lambda-responses"
    api_security_group_id       = "sg-12345678"
    api_handler_role_arn        = "arn:aws:iam::123456789012:role/bt-test-APIHandlerRole"
    function_tools_secret_key   = "test-secret-key"
    use_quarantine_vpc          = false
  }

  assert {
    condition = one([
      for s in jsondecode(aws_iam_role_policy.automation_cron_topic_map_report_read.policy).Statement : s.Resource
      if s.Sid == "TopicMapReportDecrypt"
    ]) == [var.kms_key_arn]
    error_message = "Without an external key, AutomationCron must decrypt with the managed key only."
  }
}

run "automation_cron_decrypts_with_external_key" {
  command = plan
  module { source = "./modules/services" }

  variables {
    braintrust_org_name            = "bt-test-org"
    vpc_id                         = "vpc-12345678"
    service_subnet_ids             = ["subnet-11111111", "subnet-22222222"]
    postgres_username              = "bt"
    postgres_password              = "bt-password"
    postgres_host                  = "db.example.internal"
    use_redis_replication_group    = false
    redis_host                     = "redis.example.internal"
    redis_port                     = "6379"
    whitelisted_origins            = ["https://example.com"]
    kms_key_arn                    = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    code_bundle_bucket_arn         = "arn:aws:s3:::external-code-bundle-bucket"
    code_bundle_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    lambda_responses_bucket_arn    = "arn:aws:s3:::bt-test-lambda-responses"
    api_security_group_id          = "sg-12345678"
    api_handler_role_arn           = "arn:aws:iam::123456789012:role/bt-test-APIHandlerRole"
    function_tools_secret_key      = "test-secret-key"
    use_quarantine_vpc             = false
  }

  assert {
    condition = one([
      for s in jsondecode(aws_iam_role_policy.automation_cron_topic_map_report_read.policy).Statement : s.Resource
      if s.Sid == "TopicMapReportDecrypt"
    ]) == [var.kms_key_arn, var.code_bundle_bucket_kms_key_arn]
    error_message = "AutomationCron must decrypt with the external code bundle key as well as the managed key."
  }
}
