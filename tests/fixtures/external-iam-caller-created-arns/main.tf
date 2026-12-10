# A caller that creates the CA bundle secret and the usage signing key in the same apply.
# Their ARNs are unknown at plan, so the policies' counts must test whether the inputs
# are set, not the ARNs. The CA bundle ARN is a template with literal text around the
# reference, which Terraform knows isn't null. A direct reference to a new secret's
# arn, or "${...}" with nothing around it, isn't covered: it fails with Invalid count
# argument, and the variable description tells callers to create that secret first. The signing key is an object, so a direct reference works too.
resource "terraform_data" "caller_resource" {
  input = "caller"
}

module "iam" {
  source = "../../../modules/iam"

  deployment_name              = "bt-test"
  region                       = "us-east-1"
  account_id                   = "123456789012"
  iam_owner                    = "customer"
  custom_ca_bundle_secret_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:${terraform_data.caller_resource.id}"
  ai_gateway_usage_signing_key = { arn = "arn:aws:kms:us-east-1:123456789012:key/${terraform_data.caller_resource.id}" }
}
