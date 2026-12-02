mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-0123456789abcdef0" }
  }

  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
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
}

run "s3_express_loop_in_existing_vpc" {
  command = plan

  variables {
    enable_loop_runtime                       = true
    create_vpc                                = false
    existing_vpc_id                           = "vpc-0123456789abcdef0"
    existing_private_subnet_1_id              = "subnet-0123456789abcdef0"
    existing_private_subnet_2_id              = "subnet-0123456789abcdef1"
    existing_private_subnet_3_id              = "subnet-0123456789abcdef2"
    existing_public_subnet_1_id               = "subnet-0123456789abcdef3"
    brainstore_s3_express_zone_id             = "usw2-az3"
    brainstore_s3_express_realtime_wal_prefix = "custom/wal"
    brainstore_s3_express_route_table_ids     = ["rtb-0123456789abcdef0", "rtb-0123456789abcdef1"]
  }

  assert {
    condition = (
      length(module.main_vpc) == 0 &&
      aws_vpc_endpoint.brainstore_s3_express[0].vpc_id == var.existing_vpc_id &&
      aws_vpc_endpoint.brainstore_s3_express[0].route_table_ids == var.brainstore_s3_express_route_table_ids &&
      one(aws_s3_access_point.loop_runtime_active_write_markers[0].vpc_configuration).vpc_id == var.existing_vpc_id
    )
    error_message = "Use the supplied VPC and private route tables for the endpoint and Loop access point."
  }

  assert {
    condition = (
      aws_s3_access_point.loop_runtime_active_write_markers[0].name == "bt-test-usage--usw2-az3--xa-s3" &&
      toset(one(aws_s3control_directory_bucket_access_point_scope.loop_runtime_active_write_markers[0].scope).prefixes) == toset(["custom/wal/active-writes/*/usage_events:*/*"]) &&
      toset(one(aws_s3control_directory_bucket_access_point_scope.loop_runtime_active_write_markers[0].scope).permissions) == toset(["GetObject", "PutObject", "DeleteObject"])
    )
    error_message = "Loop's access point grants only the required operations on usage markers."
  }
}

run "rejects_invalid_express_zone_and_prefix" {
  command = plan

  variables {
    brainstore_s3_express_zone_id             = "us-west-2a"
    brainstore_s3_express_realtime_wal_prefix = "/custom/wal"
  }

  expect_failures = [
    var.brainstore_s3_express_zone_id,
    var.brainstore_s3_express_realtime_wal_prefix,
  ]
}

run "rejects_existing_vpc_without_express_routes" {
  command = plan

  variables {
    create_vpc                    = false
    existing_vpc_id               = "vpc-0123456789abcdef0"
    existing_private_subnet_1_id  = "subnet-0123456789abcdef0"
    existing_private_subnet_2_id  = "subnet-0123456789abcdef1"
    existing_private_subnet_3_id  = "subnet-0123456789abcdef2"
    existing_public_subnet_1_id   = "subnet-0123456789abcdef3"
    brainstore_s3_express_zone_id = "usw2-az3"
  }

  expect_failures = [var.brainstore_s3_express_route_table_ids]
}
