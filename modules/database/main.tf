locals {
  seed_credentials  = var.replicate_source_credentials_secret_arn == null ? null : jsondecode(data.aws_secretsmanager_secret_version.seed_credentials[0].secret_string)
  postgres_username = jsondecode(aws_secretsmanager_secret_version.database_secret.secret_string)["username"]
  postgres_password = jsondecode(aws_secretsmanager_secret_version.database_secret.secret_string)["password"]
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
  # Marks IAM this module owns. Merged last so callers can't override it.
  iam_tags = merge(local.common_tags, { BraintrustIAMOwner = "braintrust" })

  is_replica                 = var.replicate_source_db != null
  database_subnet_group_name = var.existing_database_subnet_group_name == null ? aws_db_subnet_group.main[0].name : var.existing_database_subnet_group_name
  rds_security_group_ids     = length(var.custom_security_group_ids) > 0 ? var.custom_security_group_ids : [aws_security_group.rds[0].id]

  postgres_parameters = merge({
    # Already the default in PG 15+; explicit to satisfy static checkers.
    "rds.force_ssl"                       = { value = "1", apply_method = "pending-reboot" }
    "idle_in_transaction_session_timeout" = { value = "900000", apply_method = "immediate" }
    "random_page_cost"                    = { value = "1", apply_method = "immediate" }
    "shared_preload_libraries"            = { value = "pg_stat_statements,pg_hint_plan,pg_cron", apply_method = "pending-reboot" }
    "statement_timeout"                   = { value = "3600000", apply_method = "immediate" }
  }, var.postgres_parameters)
}

resource "aws_db_instance" "main" {
  identifier     = "${var.deployment_name}-main"
  engine         = "postgres"
  engine_version = var.postgres_version

  instance_class = var.postgres_instance_type

  storage_encrypted     = true
  allocated_storage     = var.postgres_storage_size
  max_allocated_storage = var.postgres_max_storage_size
  storage_type          = var.postgres_storage_type
  storage_throughput    = var.postgres_storage_type == "gp3" ? var.postgres_storage_throughput : null
  iops                  = var.postgres_storage_iops
  multi_az              = var.multi_az

  # A read replica inherits these from its source and the API rejects them.
  db_name  = local.is_replica ? null : "postgres"
  username = local.is_replica ? null : local.postgres_username
  password = local.is_replica ? null : local.postgres_password

  replicate_source_db = var.replicate_source_db

  db_subnet_group_name   = local.database_subnet_group_name
  parameter_group_name   = aws_db_parameter_group.main.name
  vpc_security_group_ids = local.rds_security_group_ids

  monitoring_interval = 60
  monitoring_role_arn = aws_iam_role.db_monitoring.arn

  # RDS rejects a final snapshot when deleting a read replica.
  skip_final_snapshot       = local.is_replica
  final_snapshot_identifier = local.is_replica ? null : "${var.deployment_name}-main-final-snapshot-${random_id.snapshot_suffix.hex}"
  copy_tags_to_snapshot     = true
  backup_retention_period   = var.backup_retention_period
  backup_window             = var.backup_window
  apply_immediately         = var.apply_immediately
  maintenance_window        = var.maintenance_window

  performance_insights_enabled          = true
  performance_insights_retention_period = 7

  allow_major_version_upgrade = true
  auto_minor_version_upgrade  = var.auto_minor_version_upgrade
  deletion_protection         = !var.DANGER_disable_deletion_protection

  kms_key_id = var.kms_key_arn

  tags = local.common_tags

  lifecycle {
    # These can't be changed without recreating the RDS instance
    ignore_changes = [
      identifier,
      kms_key_id,
      storage_encrypted,
      db_subnet_group_name,
      db_name
    ]
  }
}

resource "random_id" "snapshot_suffix" {
  byte_length = 4
}

resource "aws_db_parameter_group" "main" {
  name_prefix = "${var.deployment_name}-main"
  family      = "postgres${split(".", var.postgres_version)[0]}"
  description = "DB parameter group for the Braintrust main database"

  dynamic "parameter" {
    for_each = local.postgres_parameters
    content {
      name         = parameter.key
      value        = parameter.value.value
      apply_method = parameter.value.apply_method
    }
  }

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [name_prefix, description]
  }

  tags = local.common_tags
}

resource "aws_db_subnet_group" "main" {
  count       = var.existing_database_subnet_group_name == null ? 1 : 0
  name_prefix = "${var.deployment_name}-main"
  description = "Subnet group for the Braintrust main database"
  subnet_ids  = var.database_subnet_ids

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [name_prefix]
  }

  tags = local.common_tags
}

resource "aws_iam_role" "db_monitoring" {
  name = "${var.deployment_name}-db-monitoring"

  assume_role_policy = jsonencode({ # nosemgrep
    Version = "2008-10-17"
    Statement = [
      {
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
    ignore_changes = [name]
  }

  tags = local.iam_tags
}

resource "aws_iam_role_policy_attachment" "db_monitoring" {
  role       = aws_iam_role.db_monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

data "aws_secretsmanager_random_password" "database_secret" {
  password_length     = 16
  exclude_characters  = "\"'@/\\"
  exclude_punctuation = true
}

data "aws_secretsmanager_secret_version" "seed_credentials" {
  count = var.replicate_source_credentials_secret_arn == null ? 0 : 1

  secret_id = var.replicate_source_credentials_secret_arn
}

resource "aws_secretsmanager_secret_version" "database_secret" {
  secret_id = aws_secretsmanager_secret.database_secret.id
  secret_string = jsonencode({
    username = local.seed_credentials == null ? "postgres" : local.seed_credentials["username"]
    password = local.seed_credentials == null ? data.aws_secretsmanager_random_password.database_secret.random_password : local.seed_credentials["password"]
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}

resource "aws_secretsmanager_secret" "database_secret" {
  name_prefix = "${var.deployment_name}/DatabaseSecret-"
  description = "Username/password for the main Braintrust RDS database"
  kms_key_id  = var.kms_key_arn

  lifecycle {
    ignore_changes = [name, name_prefix]
  }

  tags = local.common_tags
}

resource "aws_secretsmanager_secret" "database_url" {
  name_prefix = "${var.deployment_name}/DatabaseUrl-"
  description = "Postgres URL for the Braintrust RDS database"
  kms_key_id  = var.kms_key_arn

  tags = local.common_tags
}

resource "aws_secretsmanager_secret_version" "database_url" {
  secret_id = aws_secretsmanager_secret.database_url.id
  # urlencode uses query-string encoding for spaces; PostgreSQL URIs require %20.
  secret_string = "postgres://${replace(urlencode(local.postgres_username), "+", "%20")}:${replace(urlencode(local.postgres_password), "+", "%20")}@${aws_db_instance.main.address}:${aws_db_instance.main.port}/postgres?sslmode=require"
}

#------------------------------------------------------------------------------
# Security groups
#------------------------------------------------------------------------------
resource "aws_security_group" "rds" {
  count  = length(var.custom_security_group_ids) == 0 ? 1 : 0
  name   = "${var.deployment_name}-rds"
  vpc_id = var.vpc_id
  tags   = merge({ "Name" = "${var.deployment_name}-rds" }, local.common_tags)
}

resource "aws_vpc_security_group_ingress_rule" "rds_allow_ingress_from_authorized_security_groups" {
  for_each = length(var.custom_security_group_ids) == 0 ? var.authorized_security_groups : {}

  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  referenced_security_group_id = each.value
  description                  = "Allow TCP/5432 (PostgreSQL) inbound to RDS from ${each.key}."

  security_group_id = aws_security_group.rds[0].id
  tags              = local.common_tags
}

# Loop starts after Gateway, which depends on database migration. Keep its rule
# separate so the migration Lambda's baseline ingress can be created first.
resource "aws_vpc_security_group_ingress_rule" "rds_allow_ingress_from_loop_runtime_security_groups" {
  for_each = length(var.custom_security_group_ids) == 0 ? var.loop_runtime_security_groups : {}

  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  referenced_security_group_id = each.value
  description                  = "Allow TCP/5432 (PostgreSQL) inbound to RDS from ${each.key}."

  security_group_id = aws_security_group.rds[0].id
  tags              = local.common_tags
}
