# Caller-provided Sandbox Service checkpoint bucket.
# The URI s3://<bucket>/sandbox-filesystems is the checkpoint store identity.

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
  enable_loop_runtime    = true
  create_sandbox_service = true
  enable_sandbox_service = true
}

run "existing_aes256_bucket_keeps_the_checkpoint_uri" {
  command = plan

  variables {
    existing_sandbox_filesystems_bucket_arn = "arn:aws:s3:::existing-sandbox-checkpoints"
  }

  assert {
    condition     = output.sandbox_service_checkpoint_store == "s3://existing-sandbox-checkpoints/sandbox-filesystems"
    error_message = "An existing checkpoint bucket must keep the URI s3://<bucket>/sandbox-filesystems."
  }

  assert {
    condition = [
      for statement in jsondecode(module.sandbox_service[0].checkpoint_access_policy).Statement : statement.Sid
    ] == ["AllowListCheckpointPrefix", "AllowReadWriteCheckpoints"]
    error_message = "SSE-S3 checkpoints must not grant workers access to a KMS key."
  }
}

run "existing_kms_bucket_grants_only_that_key" {
  command = plan

  variables {
    existing_sandbox_filesystems_bucket_arn         = "arn:aws:s3:::existing-sandbox-checkpoints"
    existing_sandbox_filesystems_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/checkpoint-key"
  }

  assert {
    condition     = output.sandbox_service_checkpoint_store == "s3://existing-sandbox-checkpoints/sandbox-filesystems"
    error_message = "A KMS key on an existing checkpoint bucket must not change the checkpoint URI."
  }

  assert {
    condition = (
      length(jsondecode(module.sandbox_service[0].checkpoint_access_policy).Statement) == 3 &&
      jsondecode(module.sandbox_service[0].checkpoint_access_policy).Statement[2].Resource == var.existing_sandbox_filesystems_bucket_kms_key_arn &&
      jsondecode(module.sandbox_service[0].checkpoint_access_policy).Statement[2].Condition.StringEquals["kms:ViaService"] == "s3.us-east-1.amazonaws.com"
    )
    error_message = "Workers must receive only the caller's checkpoint key through regional S3."
  }
}

run "caller_creates_checkpoint_bucket_in_same_apply" {
  command = plan
  module { source = "./tests/fixtures/computed-checkpoint-bucket" }
  providers = {
    aws    = aws
    http   = http
    random = random
  }
}

run "rejects_missing_caller_bucket" {
  command = plan
  variables { create_sandbox_filesystems_bucket = false }
  expect_failures = [var.create_sandbox_filesystems_bucket]
}

run "rejects_conflicting_bucket_ownership" {
  command = plan
  variables {
    create_sandbox_filesystems_bucket       = true
    existing_sandbox_filesystems_bucket_arn = "arn:aws:s3:::existing-sandbox-checkpoints"
  }
  expect_failures = [var.create_sandbox_filesystems_bucket]
}

run "checkpoint_inputs_can_stay_set_with_loop_off" {
  command = plan
  variables {
    enable_loop_runtime                             = false
    create_sandbox_filesystems_bucket               = false
    existing_sandbox_filesystems_bucket_arn         = "arn:aws:s3:::existing-sandbox-checkpoints"
    existing_sandbox_filesystems_bucket_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/checkpoint-key"
  }
  assert {
    condition     = output.sandbox_service_checkpoint_store == null && length(module.sandbox_service) == 0
    error_message = "Checkpoint inputs must not activate Sandbox Service when Loop is off."
  }
}
