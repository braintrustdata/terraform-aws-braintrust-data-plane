# A caller that creates, in the same apply as this module, every input that external
# IAM mode accepts a non-empty value for. The role lookups must still read at plan
# time. An input that the module uses in a count is a template with literal text
# around the reference, so Terraform knows it isn't null. Add each new
# caller-supplied input here. The inputs that external mode requires to be null or
# empty stay out, and have to be literals.
resource "terraform_data" "caller_resource" {
  input = "caller"
}

module "dataplane" {
  source = "../../.."

  braintrust_org_name = "test-org"
  primary_org_name    = "test-org"
  deployment_name     = "bt-test"

  create_iam               = false
  brainstore_enable_export = true

  create_vpc                   = false
  existing_vpc_id              = "vpc-${terraform_data.caller_resource.id}"
  existing_private_subnet_1_id = "subnet-1-${terraform_data.caller_resource.id}"
  existing_private_subnet_2_id = "subnet-2-${terraform_data.caller_resource.id}"
  existing_private_subnet_3_id = "subnet-3-${terraform_data.caller_resource.id}"
  existing_public_subnet_1_id  = "subnet-4-${terraform_data.caller_resource.id}"

  enable_quarantine_vpc                   = true
  existing_quarantine_vpc_id              = "vpc-q-${terraform_data.caller_resource.id}"
  existing_quarantine_private_subnet_1_id = "subnet-5-${terraform_data.caller_resource.id}"
  existing_quarantine_private_subnet_2_id = "subnet-6-${terraform_data.caller_resource.id}"
  existing_quarantine_private_subnet_3_id = "subnet-7-${terraform_data.caller_resource.id}"

  kms_key_arn                  = "arn:aws:kms:us-east-1:123456789012:key/${terraform_data.caller_resource.id}"
  custom_ca_bundle_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:ca-${terraform_data.caller_resource.id}"
  custom_ca_bundle_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/ca-${terraform_data.caller_resource.id}"
  existing_brainstore_license_key_secret = {
    arn         = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license-${terraform_data.caller_resource.id}"
    kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/license-${terraform_data.caller_resource.id}"
  }
  create_brainstore_s3_bucket                = false
  existing_brainstore_s3_bucket_arn          = "arn:aws:s3:::brainstore-${terraform_data.caller_resource.id}"
  existing_brainstore_s3_bucket_kms_key_arn  = "arn:aws:kms:us-east-1:123456789012:key/brainstore-${terraform_data.caller_resource.id}"
  existing_attachment_s3_bucket_arn          = "arn:aws:s3:::attachments-${terraform_data.caller_resource.id}"
  existing_attachment_s3_bucket_kms_key_arn  = "arn:aws:kms:us-east-1:123456789012:key/attachments-${terraform_data.caller_resource.id}"
  external_attachment_s3_bucket_arns         = ["arn:aws:s3:::external-${terraform_data.caller_resource.id}"]
  external_attachment_s3_bucket_kms_key_arns = ["arn:aws:kms:us-east-1:123456789012:key/external-${terraform_data.caller_resource.id}"]
  diagnostics_transcript_log_group_name      = "transcripts-${terraform_data.caller_resource.id}"
  braintrust_api_extra_secrets               = [{ name = "API_EXTRA", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:api-${terraform_data.caller_resource.id}" }]
  ai_gateway_extra_secrets                   = [{ name = "GATEWAY_EXTRA", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:gateway-${terraform_data.caller_resource.id}" }]
  brainstore_extra_secrets                   = [{ name = "BRAINSTORE_EXTRA", valueFrom = "arn:aws:secretsmanager:us-east-1:123456789012:secret:brainstore-${terraform_data.caller_resource.id}" }]
  ai_gateway_usage_signing_key               = { arn = "arn:aws:kms:us-east-1:123456789012:key/signing-${terraform_data.caller_resource.id}" }
  function_secret_keys                       = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:function-keyring-${terraform_data.caller_resource.id}" }
  service_token_secret_keys                  = { secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-token-keyring-${terraform_data.caller_resource.id}" }

  custom_domain                      = "bt.example.com"
  custom_certificate_arn             = "arn:aws:acm:us-east-1:123456789012:certificate/cloudfront-${terraform_data.caller_resource.id}"
  waf_acl_id                         = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/caller/${terraform_data.caller_resource.id}"
  braintrust_api_alb_custom_domain   = "api.example.com"
  braintrust_api_alb_certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/alb-${terraform_data.caller_resource.id}"
  quarantine_proxy_url               = "https://proxy-${terraform_data.caller_resource.id}.example.com/v1/proxy"

  # External mode rejects enabled flow logs, but accepts a disabled one with a destination.
  main_vpc_flow_log       = { enabled = false, destination_type = "s3", destination_arn = "arn:aws:s3:::main-logs-${terraform_data.caller_resource.id}" }
  quarantine_vpc_flow_log = { enabled = false, destination_type = "s3", destination_arn = "arn:aws:s3:::quarantine-logs-${terraform_data.caller_resource.id}" }
}
