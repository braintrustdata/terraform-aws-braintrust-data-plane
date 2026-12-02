mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::bt-test" }
  }

  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:123456789012:loadbalancer/net/bt-test/0123456789abcdef" }
  }

  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:123456789012:targetgroup/bt-test/0123456789abcdef" }
  }

  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-west-2:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }

  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/bt-test" }
  }

  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/bt-test" }
  }

  mock_resource "aws_secretsmanager_secret" {
    defaults = { arn = "arn:aws:secretsmanager:us-west-2:123456789012:secret:bt-test-xyz123" }
  }

  mock_resource "aws_elasticache_cluster" {
    defaults = { cache_nodes = [{ address = "test.redis.example.com", port = 6379 }] }
  }

  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/bt-test" }
  }

  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-west-2:123456789012:function:bt-test" }
  }

  mock_resource "aws_lambda_layer_version" {
    defaults = { arn = "arn:aws:lambda:us-west-2:123456789012:layer:bt-test:1" }
  }

  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:123456789012:listener/net/bt-test/0123456789abcdef/0123456789abcdef" }
  }

  mock_resource "aws_elasticache_replication_group" {
    defaults = { port = 6379, primary_endpoint_address = "test.redis.example.com", member_clusters = ["bt-test"] }
  }

  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }

  mock_resource "aws_lambda_invocation" {
    defaults = { result = "{\"status\":\"complete\"}" }
  }

  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-west-2:123456789012:rule/bt-test" }
  }

  mock_resource "aws_cloudformation_stack" {
    defaults = {
      outputs = {
        NetworkConnectorArn = "arn:aws:lambda:us-west-2:123456789012:network-connector:bt-test"
        ImageArn            = "arn:aws:lambda:us-west-2:123456789012:microvm-image:bt-test"
        ImageVersion        = "1"
      }
    }
  }

  mock_resource "aws_vpc_endpoint" {
    defaults = { dns_entry = [{ dns_name = "vpce.example.com" }] }
  }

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

run "s3_express_rendered_configuration" {
  command = apply
  plan_options {
    target = [
      module.api_ecs[0].aws_ecs_task_definition.braintrust_api,
      module.api_ecs[0].aws_ecs_task_definition.braintrust_api_ingest,
      module.api_ecs[0].aws_ecs_task_definition.braintrust_api_background,
      aws_iam_role_policy.brainstore_s3_express,
      aws_iam_role_policy.loop_runtime_active_write_markers,
      aws_s3_bucket_policy.brainstore_s3_express,
      aws_vpc_endpoint.brainstore_s3_express,
      module.brainstore[0].aws_launch_template.brainstore,
      module.brainstore[0].aws_launch_template.brainstore_writer[0],
      module.brainstore[0].aws_launch_template.brainstore_fast_reader[0],
    ]
  }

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

  assert {
    condition = (
      aws_iam_role_policy.brainstore_s3_express["api"].role == "bt-test-APIHandlerRole" &&
      aws_iam_role_policy.brainstore_s3_express["brainstore"].role == "bt-test-brainstore-ec2-role" &&
      alltrue([for grant in aws_iam_role_policy.brainstore_s3_express :
        one(jsondecode(grant.policy).Statement) == {
          Effect = "Allow", Action = "s3express:CreateSession", Resource = aws_s3_directory_bucket.brainstore_s3_express[0].arn
        }
      ])
    )
    error_message = "Only API and Brainstore roles may open sessions directly on the Express bucket."
  }

  assert {
    condition = (
      aws_iam_role_policy.loop_runtime_active_write_markers[0].role == "bt-test-loop-runtime-task" &&
      one(jsondecode(aws_iam_role_policy.loop_runtime_active_write_markers[0].policy).Statement) == {
        Effect = "Allow", Action = "s3express:CreateSession", Resource = aws_s3_access_point.loop_runtime_active_write_markers[0].arn
      } &&
      jsondecode(aws_s3_bucket_policy.brainstore_s3_express[0].policy).Statement[1].Condition.ArnEquals["s3express:DataAccessPointArn"] ==
      aws_s3_access_point.loop_runtime_active_write_markers[0].arn
    )
    error_message = "Loop may open a session only through its scoped access point."
  }
}
