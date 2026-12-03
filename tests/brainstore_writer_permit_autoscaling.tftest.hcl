mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_resource "aws_lb" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/bt-automation/1234567890123456"
    }
  }
  mock_resource "aws_lb_target_group" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-automation/1234567890123456"
    }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = {
      arn = "arn:aws:iam::123456789012:instance-profile/bt-automation"
    }
  }
  mock_resource "aws_autoscaling_policy" {
    defaults = {
      arn = "arn:aws:autoscaling:us-east-1:123456789012:scalingPolicy:00000000-0000-0000-0000-000000000000:autoScalingGroupName/test:policyName/test"
    }
  }

  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }
}

variables {
  deployment_name                       = "bt-automation-writer"
  license_key_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  license_key_secret_version            = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  kms_key_arn                           = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
  vpc_id                                = "vpc-12345678"
  private_subnet_ids                    = ["subnet-12345678", "subnet-23456789", "subnet-34567890"]
  database_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-automation-writer-database"
  database_host                         = "database.example.internal"
  database_port                         = "5432"
  redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-automation-writer-redis-url"
  redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-automation-writer-service-token"
  brainstore_s3_bucket_arn              = "arn:aws:s3:::bt-automation-writer-brainstore"
  lambda_responses_s3_bucket_arn        = "arn:aws:s3:::bt-automation-writer-lambda-responses"
  code_bundle_s3_bucket_arn             = "arn:aws:s3:::bt-automation-writer-code-bundles"
  brainstore_iam_role_name              = "bt-automation-writer-brainstore"
  brainstore_instance_security_group_id = "sg-12345678"
  ai_proxy_url_ssm_parameter            = "/bt-automation-writer/ai-proxy-url"
}

run "fixed_writer_default_preserves_capacity" {
  command = plan

  module {
    source = "./modules/brainstore-ec2"
  }

  assert {
    condition = (
      aws_autoscaling_group.brainstore_writer[0].desired_capacity == 1 &&
      aws_autoscaling_group.brainstore_writer[0].wait_for_elb_capacity == 1 &&
      length(aws_cloudwatch_metric_alarm.brainstore_writer_queue_scale_out) == 0 &&
      length(aws_cloudwatch_metric_alarm.brainstore_writer_permit_scale_in) == 0
    )
    error_message = "The fixed writer pool must retain its desired capacity and have no autoscaling alarms."
  }
}

run "writer_policy_uses_queue_and_permit_metrics" {
  command = apply

  module {
    source = "./modules/brainstore-ec2"
  }

  variables {
    enable_writer_permit_autoscaling = true
    fast_reader_instance_count       = 1
    automation_writer_instance_count = 1
  }

  assert {
    condition = (
      aws_autoscaling_group.brainstore_writer[0].min_size == 1 &&
      aws_autoscaling_group.brainstore_writer[0].max_size == 2 &&
      aws_autoscaling_group.brainstore_writer[0].min_elb_capacity == 1 &&
      coalesce(aws_autoscaling_group.brainstore_writer[0].wait_for_elb_capacity, 0) == 0 &&
      aws_autoscaling_group.brainstore_writer[0].enabled_metrics == toset(["GroupInServiceInstances", "GroupDesiredCapacity"])
    )
    error_message = "The enabled ASG must keep existing bounds and collect its capacity metrics."
  }

  assert {
    condition = (
      aws_autoscaling_policy.brainstore_writer_queue_scale_out[0].step_adjustment[*].scaling_adjustment == tolist([25]) &&
      aws_autoscaling_policy.brainstore_writer_queue_scale_out[0].min_adjustment_magnitude == 1 &&
      aws_cloudwatch_metric_alarm.brainstore_writer_queue_scale_out[0].datapoints_to_alarm == 3 &&
      aws_cloudwatch_metric_alarm.brainstore_writer_queue_scale_out[0].evaluation_periods == 5 &&
      aws_autoscaling_policy.brainstore_writer_permit_scale_in[0].scaling_adjustment == -1 &&
      aws_autoscaling_policy.brainstore_writer_permit_scale_in[0].cooldown == 900 &&
      aws_cloudwatch_metric_alarm.brainstore_writer_permit_scale_in[0].threshold == 70 &&
      aws_cloudwatch_metric_alarm.brainstore_writer_permit_scale_in[0].datapoints_to_alarm == 6
    )
    error_message = "Writer scale actions and evaluation windows must match the SaaS policy."
  }

  assert {
    condition = (
      length([for query in aws_cloudwatch_metric_alarm.brainstore_writer_queue_scale_out[0].metric_query : query if startswith(query.id, "merge_")]) == 4 &&
      length([for query in aws_cloudwatch_metric_alarm.brainstore_writer_permit_scale_in[0].metric_query : query if length(query.metric) > 0]) == 10 &&
      alltrue([
        for query in aws_cloudwatch_metric_alarm.brainstore_writer_permit_scale_in[0].metric_query :
        query.id != "reports" ? true : one(query.metric).stat == "SampleCount"
      ])
    )
    error_message = "The alarms must read merge backlog from every pool and verify the writer permit sample count."
  }
}
