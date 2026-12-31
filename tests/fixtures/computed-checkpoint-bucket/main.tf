# The caller owns both resources. Their ARNs are unknown during the first plan.
resource "aws_s3_bucket" "checkpoints" {}
resource "aws_kms_key" "checkpoints" {}

module "dataplane" {
  source = "../../.."

  deployment_name        = "bt-test"
  braintrust_org_name    = "test-org"
  primary_org_name       = "test-org"
  brainstore_license_key = "test-license"
  enable_loop_runtime    = true

  create_sandbox_filesystems_bucket               = false
  existing_sandbox_filesystems_bucket_arn         = aws_s3_bucket.checkpoints.arn
  existing_sandbox_filesystems_bucket_kms_key_arn = aws_kms_key.checkpoints.arn
}
