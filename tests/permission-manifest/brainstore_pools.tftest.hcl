# Generation profile for modules/brainstore-pools (internal-only Brainstore
# dedicated compute pools). See iam.tftest.hcl.
#
# The run sets every optional secret and key, so the manifest shows the
# statements that only those inputs add. The pool hosts and reader tasks use the
# shared Brainstore role from modules/iam, so the module's own role is the task
# execution role. The keyring secrets are the caller's keyrings, which the root
# passes when the deployment supplies them, and the license inputs are the
# existing license secret and its key.

mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_partition" {
    defaults = { partition = "aws-manifest", dns_suffix = "amazonaws.com" }
  }

  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/bt-manifest-pools-01/1111111111111111" }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-manifest-pools-01/1111111111111111/3333333333333333" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }
  mock_resource "aws_autoscaling_group" {
    defaults = { arn = "arn:aws-manifest:autoscaling:us-east-1:123456789012:autoScalingGroup:11111111-1111-1111-1111-111111111111:autoScalingGroupName/bt-manifest-brainstore-pool" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { revision = 3 }
  }
  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws-manifest:lambda:us-east-1:123456789012:function:bt-manifest-pools" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws-manifest:events:us-east-1:123456789012:rule/bt-manifest-brainstore-pool-cron" }
  }
  mock_resource "aws_lambda_invocation" {
    defaults = {
      result = "{\"synced_pools\":[],\"skipped_pools\":[],\"pending_pools\":[]}"
    }
  }

  # Apply mode materializes concrete values, and the provider validates many of
  # them as ARNs. These defaults only keep that validation happy. The role and
  # the instance profile get their own through override_resource.
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws-manifest:iam::123456789012:role/manifest-unoverridden" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws-manifest:iam::123456789012:instance-profile/manifest-unoverridden" }
  }
}

mock_provider "random" {}

mock_provider "http" {
  source = "./tests/mocks/http"
}

run "brainstore_pools" {
  command = apply
  module { source = "./modules/brainstore-pools" }

  variables {
    benchmark_runner_image                = "123456789012.dkr.ecr.us-east-1.amazonaws.com/benchmark-runner@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    ecs_backlog_namespace                 = "Braintrust/bt-manifest/ECSReaders"
    deployment_name                       = "bt-manifest"
    kms_key_arn                           = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000001"
    permissions_boundary_arn              = "arn:aws-manifest:iam::123456789012:policy/bt-manifest-boundary"
    custom_tags                           = { Team = "manifest" }
    brainstore_iam_role_name              = "manifest-iam.brainstore"
    brainstore_iam_role_arn               = "arn:aws-manifest:iam::123456789012:role/manifest-iam.brainstore"
    vpc_id                                = "vpc-0123456789abcdef0"
    private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"]
    authorized_security_groups            = { "API" = "sg-0123456789abcdef0" }
    brainstore_instance_security_group_id = "sg-0123456789abcdef1"
    max_instances_per_size                = 16
    alb_count                             = 2
    alb_idle_timeout                      = 600
    alb_client_keep_alive                 = 1800
    log_retention_days                    = 30
    brainstore_version                    = "v2.26.0"
    braintrust_api_url                    = "http://api.internal"
    monitoring_telemetry                  = "status,metrics"
    skip_pg_for_brainstore_objects        = "all"
    extra_env_vars                        = { BRAINSTORE_MAX_SEGMENTS_FOR_SEARCH = "25000" }
    extra_secrets = [{
      name      = "EXAMPLE_SDK_KEY"
      valueFrom = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:pool-extra-AbCdEf:sdk-key::"
    }]
    brainstore_s3_bucket_arn       = "arn:aws-manifest:s3:::bt-manifest-brainstore-0"
    lambda_responses_s3_bucket_arn = "arn:aws-manifest:s3:::bt-manifest-lambda-responses-0"
    code_bundle_s3_bucket_arn      = "arn:aws-manifest:s3:::bt-manifest-code-bundles-0"
    locks_s3_path                  = "/brainstore/locks"
    database_url_secret_arn        = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:bt-manifest/DatabaseUrl-AbCdEf"
    database_url_secret_version_id = "dddddddd-bbbb-cccc-dddd-eeeeeeeeeeee"
    redis_url_secret_arn           = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:bt-manifest/RedisUrl-AbCdEf"
    redis_url_secret_version_id    = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_secret_arn            = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:function-keyring-AbCdEf"
    service_token_secret_arn       = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:service-token-keyring-AbCdEf"
    license_key_secret_arn         = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:existing-license-key-AbCdEf"
    license_key_secret_version     = "11111111-2222-3333-4444-555555555555"
    license_key_kms_key_arn        = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000003"
    custom_ca_bundle_secret_arn    = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:custom-ca-bundle-AbCdEf"
    custom_ca_bundle_kms_key_arn   = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000002"

    # Pool Lambdas
    version_tag              = "v2.27.0"
    lambda_security_group_id = "sg-0123456789abcdef0"
    database_migration_id    = "migration-1"
    postgres_username        = "postgres"
    postgres_password        = "manifest-password"
    postgres_host            = "db.internal"
    postgres_port            = 5433
    service_token_secret_key = "manifest-service-token"
  }

  override_resource {
    target = aws_iam_role.task_execution
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-brainstore_pools.task_execution"
      id  = "manifest-brainstore_pools.task_execution"
    }
  }
  override_resource {
    target = aws_lb_listener.pools["01"]
    values = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-manifest-pools-01/1111111111111111/3333333333333333" }
  }
  override_resource {
    target = aws_lb_listener.pools["02"]
    values = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:listener/app/bt-manifest-pools-02/2222222222222222/4444444444444444" }
  }
  override_resource {
    target = aws_autoscaling_group.pool_host["s"]
    values = { arn = "arn:aws-manifest:autoscaling:us-east-1:123456789012:autoScalingGroup:11111111-1111-1111-1111-111111111111:autoScalingGroupName/bt-manifest-brainstore-pool-s" }
  }
  override_resource {
    target = aws_autoscaling_group.pool_host["m"]
    values = { arn = "arn:aws-manifest:autoscaling:us-east-1:123456789012:autoScalingGroup:22222222-2222-2222-2222-222222222222:autoScalingGroupName/bt-manifest-brainstore-pool-m" }
  }
  override_resource {
    target = aws_autoscaling_group.pool_host["l"]
    values = { arn = "arn:aws-manifest:autoscaling:us-east-1:123456789012:autoScalingGroup:33333333-3333-3333-3333-333333333333:autoScalingGroupName/bt-manifest-brainstore-pool-l" }
  }
  override_resource {
    target = aws_autoscaling_group.pool_host["xl"]
    values = { arn = "arn:aws-manifest:autoscaling:us-east-1:123456789012:autoScalingGroup:44444444-4444-4444-4444-444444444444:autoScalingGroupName/bt-manifest-brainstore-pool-xl" }
  }
  override_resource {
    target = aws_iam_instance_profile.pool_host
    values = { arn = "arn:aws-manifest:iam::123456789012:instance-profile/manifest-brainstore_pools.pool_host" }
  }

  override_resource {
    target = aws_lambda_function.pool_sync
    values = { arn = "arn:aws-manifest:lambda:us-east-1:123456789012:function:bt-manifest-BrainstorePoolDeployment" }
  }
  override_resource {
    target = aws_lambda_function.pool_cron
    values = { arn = "arn:aws-manifest:lambda:us-east-1:123456789012:function:bt-manifest-BrainstorePoolCron" }
  }
  override_resource {
    target = aws_iam_role.pool_sync
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-brainstore_pools.pool_sync"
      id  = "manifest-brainstore_pools.pool_sync"
    }
  }
  override_resource {
    target = aws_iam_role.pool_cron
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-brainstore_pools.pool_cron"
      id  = "manifest-brainstore_pools.pool_cron"
    }
  }

  override_data {
    target = data.http.pool_deployment_artifact
    values = {
      status_code   = 200
      response_body = "lambda/BrainstorePoolDeployment/versions/a1b2c3d4e5f6.zip"
    }
  }
  override_data {
    target = data.aws_iam_policy_document.lambda_assume_role
    values = { json = "{\"ManifestDocument\":\"data.aws_iam_policy_document.lambda_assume_role\"}" }
  }
  override_data {
    target = data.aws_iam_policy_document.ecs_task_assume_role
    values = { json = "{\"ManifestDocument\":\"data.aws_iam_policy_document.ecs_task_assume_role\"}" }
  }
}
