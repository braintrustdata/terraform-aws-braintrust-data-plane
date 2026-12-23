# Generation profile for modules/brainstore-ecs (internal-only Brainstore on ECS). See
# iam.tftest.hcl.
#
# The run sets every optional secret and key, and turns on the Datadog agent, so
# the manifest shows the statements that only those inputs add. The hosts and the
# Brainstore task use the shared Brainstore role from modules/iam, so the module's
# own roles are the task execution role and the Datadog agent task role. The keyring
# secrets are the caller's keyrings, which the root passes when the deployment
# supplies them, and the license inputs are the existing license secret and its key.

mock_provider "aws" {
  source = "./tests/mocks/aws"

  mock_data "aws_partition" {
    defaults = { partition = "aws-manifest", dns_suffix = "amazonaws.com" }
  }

  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/bt-manifest-bs-burst/1111111111111111" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws-manifest:elasticloadbalancing:us-east-1:123456789012:targetgroup/bt-manifest-bs-burst/2222222222222222" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }
  mock_resource "aws_autoscaling_group" {
    defaults = { arn = "arn:aws-manifest:autoscaling:us-east-1:123456789012:autoScalingGroup:11111111-1111-1111-1111-111111111111:autoScalingGroupName/bt-manifest-brainstore-burst" }
  }

  # Apply mode materializes concrete values, and the provider validates many of
  # them as ARNs. These defaults only keep that validation happy. The roles and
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

run "brainstore_ecs_reader" {
  command = apply
  module { source = "./modules/brainstore-ecs" }

  variables {
    ecs_backlog_namespace                 = "Braintrust/bt-manifest/ECSReaders"
    deployment_name                       = "bt-manifest"
    fleet_name                            = "burst"
    role                                  = "reader"
    kms_key_arn                           = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000001"
    permissions_boundary_arn              = "arn:aws-manifest:iam::123456789012:policy/bt-manifest-boundary"
    custom_tags                           = { Team = "manifest" }
    brainstore_iam_role_name              = "manifest-iam.brainstore"
    brainstore_iam_role_arn               = "arn:aws-manifest:iam::123456789012:role/manifest-iam.brainstore"
    ecs_cluster_name                      = "bt-manifest"
    ecs_cluster_arn                       = "arn:aws-manifest:ecs:us-east-1:123456789012:cluster/bt-manifest"
    vpc_id                                = "vpc-0123456789abcdef0"
    private_subnet_ids                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"]
    authorized_security_groups            = { "API" = "sg-0123456789abcdef0" }
    brainstore_instance_security_group_id = "sg-0123456789abcdef1"
    instance_type                         = "m7gd.4xlarge"
    min_count                             = 2
    max_count                             = 10
    cpu_target_utilization                = 60
    alb_idle_timeout                      = 600
    alb_client_keep_alive                 = 1800
    deregistration_delay                  = 30
    log_retention_days                    = 30
    brainstore_version                    = "v2.26.0"
    braintrust_api_url                    = "http://api.internal"
    monitoring_telemetry                  = "status,metrics"
    skip_pg_for_brainstore_objects        = "all"
    extra_env_vars                        = { BRAINSTORE_MAX_SEGMENTS_FOR_SEARCH = "25000" }
    extra_secrets = [
      { name = "LAUNCHDARKLY_SDK_KEY", valueFrom = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:burst-extra-AbCdEf" },
    ]
    brainstore_s3_bucket_arn                      = "arn:aws-manifest:s3:::bt-manifest-brainstore-0"
    lambda_responses_s3_bucket_arn                = "arn:aws-manifest:s3:::bt-manifest-lambda-responses-0"
    code_bundle_s3_bucket_arn                     = "arn:aws-manifest:s3:::bt-manifest-code-bundles-0"
    locks_s3_path                                 = "/brainstore/locks"
    database_url_secret_arn                       = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:bt-manifest/DatabaseUrl-AbCdEf"
    database_url_secret_version_id                = "dddddddd-bbbb-cccc-dddd-eeeeeeeeeeee"
    redis_url_secret_arn                          = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:bt-manifest/RedisUrl-AbCdEf"
    redis_url_secret_version_id                   = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    function_secret_arn                           = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:function-keyring-AbCdEf"
    service_token_secret_arn                      = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:service-token-keyring-AbCdEf"
    license_key_secret_arn                        = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:existing-license-key-AbCdEf"
    license_key_secret_version                    = "11111111-2222-3333-4444-555555555555"
    license_key_kms_key_arn                       = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000003"
    custom_ca_bundle_secret_arn                   = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:custom-ca-bundle-AbCdEf"
    custom_ca_bundle_kms_key_arn                  = "arn:aws-manifest:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000002"
    internal_observability_enabled                = true
    internal_observability_api_key_secret_arn     = "arn:aws-manifest:secretsmanager:us-east-1:123456789012:secret:datadog-api-key-AbCdEf"
    internal_observability_api_key_secret_version = "22222222-3333-4444-5555-666666666666"
    internal_observability_env_name               = "manifest"
    internal_observability_region                 = "us1"
  }

  override_resource {
    target = aws_iam_role.task_execution
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-brainstore_ecs.task_execution"
      id  = "manifest-brainstore_ecs.task_execution"
    }
  }
  override_resource {
    target = aws_iam_role.datadog_agent_task[0]
    values = {
      arn = "arn:aws-manifest:iam::123456789012:role/manifest-brainstore_ecs.datadog_agent_task"
      id  = "manifest-brainstore_ecs.datadog_agent_task"
    }
  }
  override_resource {
    target = aws_iam_instance_profile.host
    values = { arn = "arn:aws-manifest:iam::123456789012:instance-profile/manifest-brainstore_ecs.host" }
  }

  override_data {
    target = data.aws_iam_policy_document.ecs_task_assume_role
    values = { json = "{\"ManifestDocument\":\"data.aws_iam_policy_document.ecs_task_assume_role\"}" }
  }
}
