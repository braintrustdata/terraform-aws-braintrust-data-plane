variable "gateway_usage_signing_key_arn" {
  type        = string
  description = "AWS KMS RSA SIGN_VERIFY key ARN. Supply the same signing key to the standalone IAM module."
}

variable "gateway_usage_signing_public_key" {
  type        = string
  description = "Base64-encoded DER SPKI public key for the Gateway usage signing key."
}

variable "brainstore_license_key" {
  description = "License value for a module-managed secret. A supplied secret object takes precedence."
  type        = string
  default     = null
  sensitive   = true
}

variable "existing_brainstore_license_key_secret" {
  description = "Existing license secret and optional KMS key."
  type = object({
    arn         = string
    kms_key_arn = optional(string)
  })
  default = null
}
