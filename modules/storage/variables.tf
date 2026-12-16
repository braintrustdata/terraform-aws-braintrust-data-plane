variable "deployment_name" {
  type        = string
  description = "The name of the deployment"
}

variable "kms_key_arn" {
  type        = string
  description = "The ARN of the KMS key to use for encrypting the S3 buckets. If not provided, AWS managed keys will be used."
  default     = null
}

variable "brainstore_s3_bucket_retention_days" {
  type        = number
  description = "The number of days to retain non-current S3 objects in the brainstore bucket. e.g. deleted objects"
  default     = 7
}

variable "brainstore_locks_s3_path" {
  type        = string
  description = "S3 path prefix under the Brainstore bucket for Brainstore locks. Lock objects under <path>/lock/ expire after 1 day."
  default     = "/locks"
}

variable "create_brainstore_s3_bucket" {
  type        = bool
  description = "Whether this module creates and manages the Brainstore S3 bucket. When false, existing_brainstore_s3_bucket_arn must be provided and no bucket resources are created."
  default     = true
}

variable "create_sandbox_filesystems_bucket" {
  type        = bool
  description = "Create the Sandbox Service checkpoint bucket. Only Sandbox Service uses it. Must be false when existing_sandbox_filesystems_bucket_arn is set."
  default     = false
}

variable "existing_sandbox_filesystems_bucket_arn" {
  type        = string
  description = "ARN of a checkpoint bucket this module has never managed. When set, create_sandbox_filesystems_bucket must be false. The module does not manage that bucket's encryption, ownership, policy, or lifecycle. The checkpoint URI stays s3://<bucket>/sandbox-filesystems."
  default     = null

  validation {
    condition     = var.create_sandbox_filesystems_bucket ? var.existing_sandbox_filesystems_bucket_arn == null : true
    error_message = "existing_sandbox_filesystems_bucket_arn must be null when this module creates the checkpoint bucket."
  }

  validation {
    condition     = var.existing_sandbox_filesystems_bucket_arn == null ? true : can(regex("^arn:aws[a-zA-Z-]*:s3:::[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.existing_sandbox_filesystems_bucket_arn))
    error_message = "existing_sandbox_filesystems_bucket_arn must be a valid S3 bucket ARN of the form arn:aws:s3:::<bucket-name>."
  }
}

variable "sandbox_checkpoint_retention_days" {
  type        = number
  default     = 14
  description = "Days before sandbox checkpoint objects expire. Shared base-image chunks are retained."

  validation {
    condition     = var.sandbox_checkpoint_retention_days >= 1 && floor(var.sandbox_checkpoint_retention_days) == var.sandbox_checkpoint_retention_days
    error_message = "sandbox_checkpoint_retention_days must be a positive integer."
  }
}

variable "existing_brainstore_s3_bucket_arn" {
  type        = string
  description = "ARN of a caller-provided Brainstore S3 bucket to consume when create_brainstore_s3_bucket is false. The module reads the bucket but does not manage its lifecycle, policy, encryption, versioning, or access configuration."
  default     = null

  validation {
    condition     = var.create_brainstore_s3_bucket ? var.existing_brainstore_s3_bucket_arn == null : var.existing_brainstore_s3_bucket_arn != null
    error_message = "existing_brainstore_s3_bucket_arn must be set when create_brainstore_s3_bucket is false, and must be null when create_brainstore_s3_bucket is true."
  }
}

variable "create_code_bundle_s3_bucket" {
  type        = bool
  description = "Whether this module creates and manages the code bundle S3 bucket. Set false only on a new stack's first apply, for a bucket this module has never managed. On a stack that omitted this input or previously set it true, false destroys the module-managed bucket."
  default     = true
}

variable "existing_code_bundle_s3_bucket_arn" {
  type        = string
  description = "ARN of a caller-provided code bundle S3 bucket to consume when create_code_bundle_s3_bucket is false. The module reads the bucket but does not manage its lifecycle, policy, encryption, versioning, CORS, or access configuration."
  default     = null

  validation {
    condition     = var.create_code_bundle_s3_bucket ? var.existing_code_bundle_s3_bucket_arn == null : var.existing_code_bundle_s3_bucket_arn != null
    error_message = "existing_code_bundle_s3_bucket_arn must be set when create_code_bundle_s3_bucket is false, and must be null when create_code_bundle_s3_bucket is true."
  }
}

variable "s3_additional_allowed_origins" {
  description = "Additional CORS origins applied to the lambda responses bucket and, when this module creates it, the code bundle bucket. An existing code bundle bucket is not modified. Supports wildcards in the domain name."
  type        = list(string)
  default     = []
}

variable "s3_code_bundle_additional_allowed_origins" {
  description = "Additional CORS origins for the code bundle bucket when this module creates it. Rejected when create_code_bundle_s3_bucket is false. Supports wildcards in the domain name."
  type        = list(string)
  default     = []

  validation {
    condition     = var.create_code_bundle_s3_bucket || length(var.s3_code_bundle_additional_allowed_origins) == 0
    error_message = "s3_code_bundle_additional_allowed_origins applies only when this module creates the code bundle bucket. Set CORS on the existing bucket directly."
  }
}

variable "s3_lambda_responses_additional_allowed_origins" {
  description = "Additional CORS origins for the lambda responses bucket. Supports wildcards in the domain name."
  type        = list(string)
  default     = []
}

variable "manage_s3_public_access_block" {
  description = "Manage all four Block Public Access settings on module-created buckets. Set false only for new deployments with protection managed outside this module; disabling it later deletes existing managed configurations."
  type        = bool
  default     = true
  nullable    = false
}

variable "manage_s3_bucket_policies" {
  description = "Write the TLS-only bucket policy on each module-created bucket. Set false when another owner writes the complete bucket policy. The root module sets it from create_iam. The module also doesn't write the policy on a Brainstore bucket it doesn't create."
  type        = bool
  default     = true
  nullable    = false
}

variable "enable_s3_bucket_abac" {
  description = "Enable attribute-based access control (ABAC) on S3 buckets managed by this module."
  type        = bool
  default     = false
}

variable "s3_server_access_logging" {
  description = "Opt-in. Configure S3 server access logging for the brainstore, code-bundle, and lambda-responses buckets. Leave null to disable. Attach the destination bucket policy that grants s3:PutObject to logging.s3.amazonaws.com before setting this variable. The destination bucket must be in the same AWS account and region, must not have Object Lock, and must use SSE-S3 (AES256) default encryption, not SSE-KMS."
  type = object({
    bucket = string
    prefix = optional(string)
  })
  default = null

  validation {
    condition = var.s3_server_access_logging == null ? true : (
      length(var.s3_server_access_logging.bucket) > 0 && (
        var.s3_server_access_logging.prefix == null ||
        var.s3_server_access_logging.prefix == "" ||
        endswith(var.s3_server_access_logging.prefix, "/")
      )
    )
    error_message = "s3_server_access_logging.bucket must be non-empty; prefix must be null, empty, or end with '/'."
  }
}

variable "custom_tags" {
  description = "Custom tags to apply to all created resources"
  type        = map(string)
  default     = {}
}
