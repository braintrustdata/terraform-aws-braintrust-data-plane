resource "aws_s3_bucket" "brainstore" {
  count = var.create_brainstore_s3_bucket ? 1 : 0

  bucket_prefix = "${var.deployment_name}-brainstore-"

  lifecycle {
    ignore_changes = [
      # S3 does not support renaming buckets
      bucket_prefix
    ]
  }

  tags = local.common_tags
}

resource "aws_s3_bucket_abac" "brainstore" {
  count = var.create_brainstore_s3_bucket && var.enable_s3_bucket_abac ? 1 : 0

  bucket = aws_s3_bucket.brainstore[0].id

  abac_status {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "brainstore" {
  count = var.create_brainstore_s3_bucket ? 1 : 0

  bucket = aws_s3_bucket.brainstore[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.kms_key_arn != null ? "aws:kms" : "AES256"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled       = var.kms_key_arn != null
    blocked_encryption_types = var.kms_key_arn != null ? ["NONE"] : []
  }
}

resource "aws_s3_bucket_versioning" "brainstore" {
  count = var.create_brainstore_s3_bucket ? 1 : 0

  bucket = aws_s3_bucket.brainstore[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

locals {
  brainstore_locks_lifecycle_prefix = "${trim(var.brainstore_locks_s3_path, "/") == "" ? "" : "${trim(var.brainstore_locks_s3_path, "/")}/"}lock/"
}

resource "aws_s3_bucket_lifecycle_configuration" "brainstore" {
  count = var.create_brainstore_s3_bucket ? 1 : 0

  depends_on = [aws_s3_bucket_versioning.brainstore]
  bucket     = aws_s3_bucket.brainstore[0].id

  rule {
    id     = "cleanup-old-versions"
    status = "Enabled"

    filter {
      # Apply to all objects in the bucket
      prefix = ""
    }

    # Delete old versions after X days
    noncurrent_version_expiration {
      noncurrent_days = var.brainstore_s3_bucket_retention_days
    }

    expiration {
      expired_object_delete_marker = true
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  rule {
    id     = "delete-index-deletion-logs"
    status = "Enabled"

    filter {
      # !IMPORTANT!: do not change this path
      prefix = "brainstore/index/delete_ops/"
    }

    expiration {
      # We use the same var for the expiration interval and the delete interval
      # in cleanup-old-versions so the total time to deletion is 2 * var.s3_bucket_retention_days
      days = var.brainstore_s3_bucket_retention_days
    }
  }

  rule {
    id     = "delete-wal-deletion-logs"
    status = "Enabled"

    filter {
      # !IMPORTANT!: do not change this path
      prefix = "brainstore/wal/delete_ops/"
    }

    expiration {
      # We use the same var for the expiration interval and the delete interval
      # in cleanup-old-versions so the total time to deletion is 2 * var.s3_bucket_retention_days
      days = var.brainstore_s3_bucket_retention_days
    }
  }

  rule {
    id     = "expire-locks"
    status = "Enabled"

    filter {
      # Brainstore object-store locks live under <locks_s3_path>/lock/.
      prefix = local.brainstore_locks_lifecycle_prefix
    }

    # Expire stale lock objects after 1 day. cleanup-old-versions then removes
    # the noncurrent versions.
    expiration {
      days = 1
    }
  }
}

resource "aws_s3_bucket_public_access_block" "brainstore" {
  count = var.create_brainstore_s3_bucket && var.manage_s3_public_access_block ? 1 : 0

  bucket = aws_s3_bucket.brainstore[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "brainstore" {
  count = var.create_brainstore_s3_bucket && var.manage_s3_bucket_policies ? 1 : 0

  bucket = aws_s3_bucket.brainstore[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.brainstore[0].arn,
          "${aws_s3_bucket.brainstore[0].arn}/*"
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
