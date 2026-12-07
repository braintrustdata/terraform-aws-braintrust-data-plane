# tflint-ignore-file: terraform_module_pinned_source

# Your existing Braintrust data plane module instantiation.
# See examples/braintrust-data-plane for full configuration options.
module "braintrust-data-plane" {
  # Optional existing bootstrap-owned SSM/ECS transcript destination.
  # Does not enable sessions by itself. See docs/diagnostics-transcripts.md.
  # diagnostics_transcript_log_group_name = "/braintrust-byoc/example/diagnostics"
  source = "github.com/braintrustdata/terraform-braintrust-data-plane"
  # ... your eixsting configuration ...

  # The optional Loop runtime is disabled by default.
  enable_voice_sessions  = false
  enable_loop_runtime    = false
  enable_sandbox_service = true
  # Loop sandboxes default to Sandbox Service (Firecracker). Stacks still on
  # Lambda MicroVMs pin the v7 values before upgrading; see MIGRATION_V8.md.
  create_sandbox_service                     = true
  create_loop_runtime_microvm                = false
  sandbox_worker_instance_types              = ["c8id.2xlarge", "c8id.4xlarge", "c8id.8xlarge", "c8id.12xlarge", "c8id.16xlarge"]
  sandbox_checkpoint_retention_days          = 14
  sandbox_service_operator_role_arn          = null
  sandbox_service_authorized_security_groups = {}
  # With create_vpc = false, supply three dedicated worker subnets.
  sandbox_service_existing_private_subnet_1_id = null
  sandbox_service_existing_private_subnet_2_id = null
  sandbox_service_existing_private_subnet_3_id = null


  # Optional Secrets Manager secrets containing the JSON keyrings for
  # FUNCTION_SECRET_KEY and SERVICE_TOKEN_SECRET_KEY. Omit to keep legacy keys.
  # Encrypt these secrets with the deployment's KMS key. After secret updates,
  # apply Terraform, redeploy ECS tasks, and refresh Brainstore instances.
  # function_secret_keys = {
  #   secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-function-keys-AbCdEf"
  # }
  # service_token_secret_keys = {
  #   secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-service-token-keys-AbCdEf"
  # }

  # Optional Secrets Manager secrets containing the JSON keyrings for
  # FUNCTION_SECRET_KEY and SERVICE_TOKEN_SECRET_KEY. Omit to keep legacy keys.
  # Encrypt these secrets with the deployment's KMS key. After secret updates,
  # apply Terraform, redeploy ECS tasks, and refresh Brainstore instances.
  # function_secret_keys = {
  #   secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-function-keys-AbCdEf"
  # }
  # service_token_secret_keys = {
  #   secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:braintrust-service-token-keys-AbCdEf"
  # }

  # For new deployments, manage_s3_public_access_block = false delegates bucket
  # public-access protection to AWS defaults and customer controls (see README).
  # Optional networking inputs, including create_secrets_manager_vpc_endpoint,
  # and URL-security inputs are shown in examples/braintrust-data-plane/main.tf.
}

###############################################################################
# CloudFront Standard Logging (V2) to S3
#
# This configuration enables CloudFront standard access logging using AWS's
# V2 logging API. Logs are delivered to an S3 bucket in Parquet format in this example.
#
# You might consider putting this in a separate file to keep your main.tf clean.
#
# Reference: https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_distribution#with-v2-logging-to-s3
###############################################################################

# Log delivery source - references the Braintrust CloudFront distribution from your existing module
resource "aws_cloudwatch_log_delivery_source" "cloudfront" {
  name         = "braintrust-cloudfront-logs"
  log_type     = "ACCESS_LOGS"
  resource_arn = module.braintrust-data-plane.cloudfront_distribution_arn
}

# Log delivery destination - the S3 bucket you want to use for logging
resource "aws_cloudwatch_log_delivery_destination" "s3" {
  name          = "braintrust-cloudfront-logs-s3"
  output_format = "parquet"

  delivery_destination_configuration {
    destination_resource_arn = "<YOUR_S3_BUCKET_ARN>"
  }
}

# Log delivery - connects the source to the destination
resource "aws_cloudwatch_log_delivery" "cloudfront_to_s3" {
  delivery_source_name     = aws_cloudwatch_log_delivery_source.cloudfront.name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.s3.arn

  s3_delivery_configuration {
    suffix_path = "/braintrust/{DistributionId}/{yyyy}/{MM}/{dd}/{HH}"
  }
}
