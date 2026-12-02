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

run "markers_off_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_directory_bucket.brainstore_active_write_markers) == 0 && length(aws_vpc_endpoint.brainstore_active_write_markers) == 0 && length(aws_iam_role_policy.brainstore_active_write_markers) == 0
    error_message = "The default must create no marker storage, network, or IAM resources."
  }
}

run "markers_provisioned_without_application_cutover" {
  command = plan

  variables {
    brainstore_active_write_marker_zone_id = "usw2-az3"
  }

  assert {
    condition     = aws_s3_directory_bucket.brainstore_active_write_markers[0].bucket == "bt-test-active-writes--usw2-az3--x-s3" && length(aws_iam_role_policy.brainstore_active_write_markers) == 2
    error_message = "The opt-in must provision the zonal directory bucket and both service role grants."
  }

  assert {
    condition     = aws_vpc_endpoint.brainstore_active_write_markers[0].vpc_endpoint_type == "Gateway" && length(aws_vpc_endpoint.brainstore_active_write_markers[0].route_table_ids) == 1
    error_message = "The managed VPC endpoint must use the existing private route table."
  }

  assert {
    condition     = !contains(keys(var.brainstore_extra_env_vars), "BRAINSTORE_ACTIVE_WRITE_MARKER_BUCKET") && !contains(keys(var.braintrust_api_extra_env_vars), "BRAINSTORE_ACTIVE_WRITE_MARKER_BUCKET")
    error_message = "Provisioning must leave application activation explicit."
  }
}
