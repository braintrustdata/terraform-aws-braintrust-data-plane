variable "deployment_name" {
  description = "Name of the deployment, used for resource naming"
  type        = string
}
variable "additional_key_policies" {
  description = "Additional IAM policy statements to append to the KMS key policy"
  type        = list(any)
  default     = []
}

variable "custom_tags" {
  description = "Custom tags to apply to all created resources"
  type        = map(string)
  default     = {}
}

variable "enable_kms_key_freeze" {
  type        = bool
  description = "Fail any plan whose configuration changes the managed KMS key or alias after this is turned on. Also fail a plan when the key is scheduled for deletion. Turn it on in an apply after the one that creates the key, and on an existing stack after the v8 upgrade, against a plan with no key or alias changes. If a plan fails reading alias/braintrust/<deployment_name> with this on, either the key doesn't exist yet, so turn this on in a later apply, or the alias was deleted; check the key's state before turning this off (see MIGRATION_V8.md). To make an agreed key change, turn it off, apply the change, then turn it back on. See MIGRATION_V8.md."
  default     = false
}
