resource "aws_s3_bucket" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket ? 1 : 0

  # S3 bucket names are globally unique so we have to use a prefix and let terraform
  # generate a random suffix to ensure uniqueness
  bucket_prefix = "${var.deployment_name}-code-bundles-"

  lifecycle {
    # S3 does not support renaming buckets
    ignore_changes  = [bucket_prefix]
    prevent_destroy = true
  }

  tags = local.common_tags
}

resource "aws_s3_bucket_abac" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket && var.enable_s3_bucket_abac ? 1 : 0

  bucket = aws_s3_bucket.code_bundle_bucket[0].id

  lifecycle {
    prevent_destroy = true
  }

  abac_status {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket ? 1 : 0

  bucket = aws_s3_bucket.code_bundle_bucket[0].id

  lifecycle {
    prevent_destroy = true
  }

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.kms_key_arn != null ? "aws:kms" : "AES256"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled       = var.kms_key_arn != null
    blocked_encryption_types = var.kms_key_arn != null ? ["NONE"] : []
  }
}

resource "aws_s3_bucket_versioning" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket ? 1 : 0

  bucket = aws_s3_bucket.code_bundle_bucket[0].id

  lifecycle {
    prevent_destroy = true
  }

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_cors_configuration" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket ? 1 : 0

  bucket = aws_s3_bucket.code_bundle_bucket[0].id

  lifecycle {
    prevent_destroy = true
  }

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["PUT", "GET", "HEAD"]
    allowed_origins = local.code_bundle_allowed_origins
    max_age_seconds = 3600
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket ? 1 : 0

  bucket     = aws_s3_bucket.code_bundle_bucket[0].id
  depends_on = [aws_s3_bucket_versioning.code_bundle_bucket]

  lifecycle {
    prevent_destroy = true
  }


  rule {
    id     = "DeleteIncompleteMultipartUploads"
    status = "Enabled"

    filter {
      prefix = ""
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }

    noncurrent_version_expiration {
      noncurrent_days = 1
    }

    expiration {
      expired_object_delete_marker = true
    }
  }
}

resource "aws_s3_bucket_public_access_block" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket && var.manage_s3_public_access_block ? 1 : 0

  bucket = aws_s3_bucket.code_bundle_bucket[0].id

  lifecycle {
    prevent_destroy = true
  }

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "code_bundle_bucket" {
  count = var.create_code_bundle_s3_bucket ? 1 : 0

  bucket = aws_s3_bucket.code_bundle_bucket[0].id

  lifecycle {
    prevent_destroy = true
  }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.code_bundle_bucket[0].arn,
          "${aws_s3_bucket.code_bundle_bucket[0].arn}/*"
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      }
    ]
  })
}
