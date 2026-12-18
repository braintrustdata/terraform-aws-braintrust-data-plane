locals {
  postgres_username = var.create_database ? jsondecode(aws_secretsmanager_secret_version.database_secret[0].secret_string)["username"] : null
  postgres_password = var.create_database ? jsondecode(aws_secretsmanager_secret_version.database_secret[0].secret_string)["password"] : null
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)

  database_subnet_group_name = var.existing_database_subnet_group_name == null ? one(aws_db_subnet_group.main[*].name) : var.existing_database_subnet_group_name
  create_security_group      = var.create_database && length(var.custom_security_group_ids) == 0
  rds_security_group_ids     = length(var.custom_security_group_ids) > 0 ? var.custom_security_group_ids : aws_security_group.rds[*].id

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
  count = var.create_database ? 1 : 0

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

  db_name  = "postgres"
  username = local.postgres_username
  password = local.postgres_password

  db_subnet_group_name   = local.database_subnet_group_name
  parameter_group_name   = aws_db_parameter_group.main[0].name
  vpc_security_group_ids = local.rds_security_group_ids

  monitoring_interval = 60
  monitoring_role_arn = var.monitoring_role_arn

  skip_final_snapshot       = false
  final_snapshot_identifier = "${var.deployment_name}-main-final-snapshot-${random_id.snapshot_suffix[0].hex}"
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
  count = var.create_database ? 1 : 0

  byte_length = 4
}

resource "aws_db_parameter_group" "main" {
  count = var.create_database ? 1 : 0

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
  count       = var.create_database && var.existing_database_subnet_group_name == null ? 1 : 0
  name_prefix = "${var.deployment_name}-main"
  description = "Subnet group for the Braintrust main database"
  subnet_ids  = var.database_subnet_ids

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [name_prefix]
  }

  tags = local.common_tags
}

data "aws_secretsmanager_random_password" "database_secret" {
  count = var.create_database ? 1 : 0

  password_length     = 16
  exclude_characters  = "\"'@/\\"
  exclude_punctuation = true
}

resource "aws_secretsmanager_secret_version" "database_secret" {
  count = var.create_database ? 1 : 0

  secret_id = aws_secretsmanager_secret.database_secret[0].id
  secret_string = jsonencode({
    username = "postgres"
    password = data.aws_secretsmanager_random_password.database_secret[0].random_password
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}

resource "aws_secretsmanager_secret" "database_secret" {
  count = var.create_database ? 1 : 0

  name_prefix = "${var.deployment_name}/DatabaseSecret-"
  description = "Username/password for the main Braintrust RDS database"
  kms_key_id  = var.kms_key_arn

  lifecycle {
    ignore_changes = [name, name_prefix]
  }

  tags = local.common_tags
}

resource "aws_secretsmanager_secret" "database_url" {
  count = var.create_database ? 1 : 0

  name_prefix = "${var.deployment_name}/DatabaseUrl-"
  description = "Postgres URL for the Braintrust RDS database"
  kms_key_id  = var.kms_key_arn

  tags = local.common_tags
}

resource "aws_secretsmanager_secret_version" "database_url" {
  count = var.create_database ? 1 : 0

  secret_id     = aws_secretsmanager_secret.database_url[0].id
  secret_string = "postgres://${local.postgres_username}:${local.postgres_password}@${aws_db_instance.main[0].address}:${aws_db_instance.main[0].port}/postgres?sslmode=require"
}

#------------------------------------------------------------------------------
# Security groups
#------------------------------------------------------------------------------
resource "aws_security_group" "rds" {
  count  = local.create_security_group ? 1 : 0
  name   = "${var.deployment_name}-rds"
  vpc_id = var.vpc_id
  tags   = merge({ "Name" = "${var.deployment_name}-rds" }, local.common_tags)
}

resource "aws_vpc_security_group_ingress_rule" "rds_allow_ingress_from_authorized_security_groups" {
  for_each = local.create_security_group ? var.authorized_security_groups : {}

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
  for_each = local.create_security_group ? var.loop_runtime_security_groups : {}

  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  referenced_security_group_id = each.value
  description                  = "Allow TCP/5432 (PostgreSQL) inbound to RDS from ${each.key}."

  security_group_id = aws_security_group.rds[0].id
  tags              = local.common_tags
}
