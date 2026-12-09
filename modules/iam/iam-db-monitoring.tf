resource "aws_iam_role" "db_monitoring" {
  count = var.create_iam ? 1 : 0

  name = local.role_names.db_monitoring
  path = local.role_paths.db_monitoring

  assume_role_policy = jsonencode({ # nosemgrep
    Version = "2008-10-17"
    Statement = [
      {
        Sid    = "AllowRDSMonitoringAssumeRole"
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "monitoring.rds.amazonaws.com"
        }
      }
    ]
  })

  permissions_boundary = var.permissions_boundary_arn

  lifecycle {
    # Some live stacks have an older physical name. Wire consumers to this
    # resource's attributes, never to role_names, so they keep that name.
    ignore_changes = [name]

    # ignore_changes keeps a renamed role's old name, while the stack that looks it
    # up uses the new one. Only the managed call needs to keep older names.
    postcondition {
      condition     = local.is_managed_call || self.name == local.role_names.db_monitoring
      error_message = "The database monitoring role is named ${self.name} in AWS, but this call names it ${local.role_names.db_monitoring}. A name change alone doesn't rename the role. Set override_iam_names[\"role.db_monitoring\"].name to ${self.name}, or replace aws_iam_role.db_monitoring[0] to rename it."
    }
  }

  tags = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "db_monitoring" {
  count = var.create_iam ? 1 : 0

  role       = aws_iam_role.db_monitoring[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}
