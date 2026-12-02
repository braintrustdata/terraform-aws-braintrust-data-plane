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
      module.brainstore[0].aws_launch_template.brainstore,
      module.brainstore[0].aws_launch_template.brainstore_writer[0],
      module.brainstore[0].aws_launch_template.brainstore_fast_reader[0],
    ]
  }

  variables {
    brainstore_s3_express_zone_id = "usw2-az3"
    enable_loop_runtime           = true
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
