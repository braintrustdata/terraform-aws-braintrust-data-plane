variable "create_key" {
  type        = bool
  description = "Provision the sandbox CA wrapping key independently of the Loop service."
}

variable "deployment_name" {
  type        = string
  description = "Name of the Braintrust deployment."
}

variable "custom_tags" {
  type        = map(string)
  description = "Additional tags for the wrapping key."
  default     = {}
}
