mock_provider "aws" {
  source = "./tests/mocks/aws"
}

variables {
  deployment_name                       = "bt-test"
  license_key_secret_arn                = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  license_key_secret_version            = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  kms_key_arn                           = null
  vpc_id                                = "vpc-12345678"
  private_subnet_ids                    = ["subnet-12345678"]
  database_secret_arn                   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:database-test"
  database_host                         = "database.example.com"
  database_port                         = "5432"
  redis_url_secret_arn                  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test-redis-url"
  redis_url_secret_version_id           = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  service_token_secret_arn              = "arn:aws:secretsmanager:us-east-1:123456789012:secret:token-test"
  braintrust_api_url                    = "http://api.example.internal:8000"
  ai_proxy_url_ssm_parameter            = "/bt-test/ai-proxy-url"
  brainstore_s3_bucket_arn              = "arn:aws:s3:::test-brainstore"
  lambda_responses_s3_bucket_arn        = "arn:aws:s3:::test-responses"
  code_bundle_s3_bucket_arn             = "arn:aws:s3:::test-code"
  instance_profile_arn                  = "arn:aws:iam::123456789012:instance-profile/bt-test-brainstore"
  brainstore_instance_security_group_id = "sg-12345678"
  instance_count                        = 0
  writer_instance_count                 = 0
  fast_reader_instance_count            = 0
  extra_env_vars                        = { BRAINSTORE_READER_ONLY_MODE = "true" }
  custom_post_install_script            = "echo POST_INSTALL_SENTINEL"
}

run "disabled_by_default" {
  command = plan
  module { source = "./modules/brainstore-ec2" }
  assert {
    condition     = length(aws_instance.inspection) == 0 && output.inspection_instance_id == null
    error_message = "Normal deployments must not create an inspection instance."
  }
}

run "private_host_without_application" {
  command = plan
  module { source = "./modules/brainstore-ec2" }
  variables { enable_inspection_instance = true }

  assert {
    condition = (
      length(aws_instance.inspection) == 1 &&
      aws_autoscaling_group.brainstore.max_size == 0 &&
      !aws_instance.inspection[0].associate_public_ip_address &&
      aws_instance.inspection[0].subnet_id == var.private_subnet_ids[0] &&
      aws_instance.inspection[0].iam_instance_profile == "bt-test-brainstore" &&
      one(aws_instance.inspection[0].vpc_security_group_ids) == var.brainstore_instance_security_group_id &&
      aws_instance.inspection[0].user_data_replace_on_change &&
      aws_instance.inspection[0].user_data_base64 == base64gzip(local.inspection_user_data)
    )
    error_message = "Inspection must use one private, disposable host with the regular node identity."
  }

  assert {
    condition = (
      strcontains(local.inspection_user_data, "install -m 0600 /dev/null /etc/brainstore.env") &&
      strcontains(local.inspection_user_data, "BRAINSTORE_READER_ONLY_MODE=true") &&
      strcontains(local.inspection_user_data, "BRAINSTORE_AI_PROXY_URL=") &&
      !strcontains(local.inspection_user_data, "docker run") &&
      !strcontains(local.inspection_user_data, "--restart always") &&
      !strcontains(local.inspection_user_data, "POST_INSTALL_SENTINEL")
    )
    error_message = "The host must prepare the private environment without launching a container or running the post-install hook."
  }
}

run "reject_serving_capacity" {
  command = plan
  module { source = "./modules/brainstore-ec2" }
  variables {
    enable_inspection_instance = true
    instance_count             = 1
  }
  expect_failures = [var.enable_inspection_instance]
}

run "reject_automation_capacity_override" {
  command = plan
  module { source = "./modules/brainstore-ec2" }
  variables {
    enable_inspection_instance     = true
    automation_writer_min_capacity = 1
    automation_writer_max_capacity = 2
  }
  expect_failures = [var.enable_inspection_instance]
}
