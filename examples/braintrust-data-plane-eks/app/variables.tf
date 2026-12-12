variable "brainstore_license_secret_arn" {
  type        = string
  description = "ARN of the AWS Secrets Manager secret containing the Brainstore license. Omit when the Loop Runtime infrastructure output supplies it."
  default     = null
}

variable "domain_name" {
  type        = string
  description = "DNS name for the Braintrust API."
}

variable "certificate_arn" {
  type        = string
  description = "Regional ACM certificate covering the API domain."
}

variable "route53_zone_id" {
  type        = string
  description = "Route 53 hosted zone for the API domain."
}

variable "source_cidrs" {
  type        = set(string)
  description = "IPv4 client networks permitted to reach the API ALB."
}
