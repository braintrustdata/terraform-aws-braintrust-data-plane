output "postgres_database_address" {
  value       = one(aws_db_instance.main[*].address)
  description = "The domain name of the main Postgres database"

  # A ready RDS instance is not reachable until baseline ingress exists.
  # Do not wait for Loop ingress: Loop itself starts after database migration.
  depends_on = [aws_vpc_security_group_ingress_rule.rds_allow_ingress_from_authorized_security_groups]
}

output "postgres_database_port" {
  value       = one(aws_db_instance.main[*].port)
  description = "The port of the main Postgres database"
}

output "postgres_database_identifier" {
  value       = one(aws_db_instance.main[*].identifier)
  description = "The identifier of the main Postgres database"
}

output "postgres_database_arn" {
  value       = one(aws_db_instance.main[*].arn)
  description = "The ARN of the main Postgres database"
}

output "postgres_allocated_storage_gib" {
  value       = one(aws_db_instance.main[*].allocated_storage)
  description = "Allocated storage for the main Postgres database in GiB"
}

output "postgres_provisioned_iops" {
  value       = one(aws_db_instance.main[*].iops)
  description = "Provisioned IOPS for the main Postgres database, or null when not configured"
}

output "postgres_database_username" {
  value       = local.postgres_username
  description = "The username for the main Postgres database"
}

output "postgres_database_password" {
  value       = local.postgres_password
  description = "The password for the main Postgres database"
  sensitive   = true
}

output "postgres_database_secret_arn" {
  value       = one(aws_secretsmanager_secret.database_secret[*].arn)
  description = "The ARN of the secret containing the main Postgres database credentials"
}

output "postgres_database_url_secret_arn" {
  value       = one(aws_secretsmanager_secret.database_url[*].arn)
  description = "The ARN of the secret containing the main Postgres database URL"
}

output "postgres_database_url_secret_version_id" {
  value       = one(aws_secretsmanager_secret_version.database_url[*].version_id)
  description = "Secrets Manager version id for the Postgres URL secret. Pin ECS secrets valueFrom to this so tasks wait for the value and URL changes force rollouts."
}

output "rds_security_group_id" {
  value       = var.create_database ? local.rds_security_group_ids[0] : null
  description = "The ID of the first security group for the RDS instance"
}
