variable "infrastructure" {
  description = "The eks_application output of the AWS data plane module."
  type = object({
    cluster_name               = string
    namespace                  = string
    region                     = string
    deployment_name            = string
    vpc_id                     = string
    private_subnet_ids         = list(string)
    node_security_group_id     = string
    services_autoscaling_group = string
    tags                       = map(string)

    org_name            = string
    primary_org_name    = string
    allowed_org_ids     = string
    telemetry           = string
    app_url             = string
    whitelisted_origins = list(string)

    brainstore_bucket     = string
    response_bucket       = string
    code_bundle_bucket    = string
    locks_s3_path         = string
    ephemeral_storage_gib = number
    brainstore_replicas = object({
      reader           = number
      fastreader       = number
      writer           = number
      automationwriter = number
    })
    wal_footer_version = string
    skip_pg_objects    = string
    attachment_bucket  = optional(string)

    postgres_secret_arn        = string
    postgres_secret_version_id = string
    redis_secret_arn           = string
    redis_secret_version_id    = string
    function_secret_arn        = string
    service_token_secret_arn   = string

    loop_runtime = optional(object({
      url                = string
      node_ports         = object({ api = number, gateway = number, brainstore = number })
      license_secret_arn = string
    }))

    quarantine = object({
      role_arn          = string
      vpc_id            = string
      subnet_ids        = list(string)
      security_group_id = string
      proxy_url         = string
    })
  })
}

variable "brainstore_license_secret_arn" {
  type        = string
  description = "Secrets Manager ARN containing the Brainstore license. The infrastructure output supplies the ARN when Loop Runtime is enabled."
  default     = null

  validation {
    condition = var.infrastructure.loop_runtime == null ? try(trimspace(var.brainstore_license_secret_arn) != "", false) : (
      var.brainstore_license_secret_arn == null || var.brainstore_license_secret_arn == var.infrastructure.loop_runtime.license_secret_arn
    )
    error_message = "Supply a Brainstore license secret ARN. When Loop Runtime is enabled, use the license from the infrastructure output."
  }
}

variable "ingress" {
  description = "HTTPS API endpoint. Subnet IDs default to the data plane private subnets. Internet-facing ingress requires at least two public subnets in the same VPC."
  type = object({
    domain_name     = string
    certificate_arn = string
    route53_zone_id = string
    source_cidrs    = set(string)
    internal        = optional(bool, true)
    subnet_ids      = optional(list(string))
  })

  validation {
    condition = (
      length(var.ingress.source_cidrs) > 0 &&
      alltrue([for cidr in var.ingress.source_cidrs : can(cidrnetmask(cidr))]) &&
      (var.ingress.internal || try(length(distinct(var.ingress.subnet_ids)) >= 2, false))
    )
    error_message = "Ingress needs IPv4 source CIDRs, and internet-facing ingress needs at least two explicit public subnet IDs."
  }
}

variable "helm_chart_version" {
  description = "Version of the Braintrust chart to deploy."
  type        = string
  default     = "7.6.0"
}
