data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_secretsmanager_secret_version" "postgres_credentials" {
  secret_id = local.postgres_credentials_secret_arn
}

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

# The bucket ARN has no region. Read the bucket only when the caller supplies
# it, and compare bucket_region with the deployment region below.
data "aws_s3_bucket" "existing_code_bundle" {
  count = var.create_code_bundle_s3_bucket ? 0 : 1

  bucket = split(":::", var.existing_code_bundle_s3_bucket_arn)[1]
}
