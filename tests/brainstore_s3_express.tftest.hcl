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

run "s3_express_off_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_directory_bucket.brainstore_s3_express) == 0 && length(aws_vpc_endpoint.brainstore_s3_express) == 0 && length(aws_iam_role_policy.brainstore_s3_express) == 0
    error_message = "The default must create no S3 Express storage, network, or IAM resources."
  }
}

run "s3_express_provisioned_without_application_cutover" {
  command = plan

  variables {
    brainstore_s3_express_zone_id             = "usw2-az3"
    brainstore_s3_express_realtime_wal_prefix = "custom/wal"
  }

  assert {
    condition     = aws_s3_directory_bucket.brainstore_s3_express[0].bucket == "bt-test-brainstore-${data.aws_caller_identity.current.account_id}--usw2-az3--x-s3" && length(aws_iam_role_policy.brainstore_s3_express) == 2
    error_message = "The opt-in must provision the zonal directory bucket and both service role grants."
  }

  assert {
    condition     = aws_vpc_endpoint.brainstore_s3_express[0].vpc_endpoint_type == "Gateway" && length(aws_vpc_endpoint.brainstore_s3_express[0].route_table_ids) == 1
    error_message = "The managed VPC endpoint must use the existing private route table."
  }

  assert {
    condition     = one(one(aws_s3_bucket_lifecycle_configuration.brainstore_active_write_markers[0].rule).filter).prefix == "custom/wal/active-writes/"
    error_message = "Marker expiration must use the selected WAL prefix."
  }

  assert {
    condition     = !contains(keys(var.brainstore_extra_env_vars), "BRAINSTORE_S3_EXPRESS_BUCKET") && !contains(keys(var.braintrust_api_extra_env_vars), "BRAINSTORE_S3_EXPRESS_BUCKET")
    error_message = "Provisioning must leave application activation explicit."
  }
}
