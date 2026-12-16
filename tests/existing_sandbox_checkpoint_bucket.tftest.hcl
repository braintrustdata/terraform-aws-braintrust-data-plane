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
}
