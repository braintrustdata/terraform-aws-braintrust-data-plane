data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_secretsmanager_secret_version" "postgres_credentials" {
  secret_id = local.postgres_credentials_secret_arn
}

data "aws_caller_identity" "current" {}

data "aws_region" "active_write_markers" {
  count = local.create_brainstore_active_write_marker_bucket ? 1 : 0
}
