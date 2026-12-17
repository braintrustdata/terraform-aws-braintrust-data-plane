variable "revision" {
  type    = string
  default = "first"
}

# Stands in for a resource of the caller's own that feeds a hashed IAM input, here
# the custom CA bundle secret. Changing the revision plans a replacement, so the
# output is unknown during that plan, as it is when an upstream resource has a
# pending change. The ARN the resource returns stays the same.
resource "terraform_data" "ca_bundle_secret" {
  input            = "arn:aws:secretsmanager:us-east-1:123456789012:secret:bt-test/ca-bundle-AbCdEf"
  triggers_replace = var.revision
}

module "dataplane" {
  source = "../../.."

  deployment_name        = "bt-test"
  braintrust_org_name    = "test-org"
  primary_org_name       = "test-org"
  brainstore_license_key = "test-license"

  create_iam = false
  ai_gateway_extra_env_vars = {
    GATEWAY_USAGE_LOCAL_SIGNING_KEY_ARN = "arn:aws:kms:us-east-1:123456789012:key/customer-signer"
  }
  braintrust_api_extra_env_vars = { GATEWAY_USAGE_SIGNING_PUBLIC_KEY = "customer-public-key" }

  create_vpc                   = false
  existing_vpc_id              = "vpc-12345678"
  existing_private_subnet_1_id = "subnet-11111111"
  existing_private_subnet_2_id = "subnet-22222222"
  existing_private_subnet_3_id = "subnet-33333333"
  existing_public_subnet_1_id  = "subnet-44444444"

  enable_quarantine_vpc                   = true
  existing_quarantine_vpc_id              = "vpc-87654321"
  existing_quarantine_private_subnet_1_id = "subnet-55555555"
  existing_quarantine_private_subnet_2_id = "subnet-66666666"
  existing_quarantine_private_subnet_3_id = "subnet-77777777"

  custom_ca_bundle_secret_arn = terraform_data.ca_bundle_secret.output
}

# The root outputs that read role ARNs from the lookups. An ARN that is unknown in
# a plan means a lookup was deferred.
output "quarantine_function_role_arn" {
  value = module.dataplane.quarantine_function_role_arn
}
