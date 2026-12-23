# When security group became optional (count), state must be moved to the indexed resource.
moved {
  from = aws_security_group.rds
  to   = aws_security_group.rds[0]
}
moved {
  from = aws_vpc_security_group_egress_rule.rds_allow_egress_all
  to   = aws_vpc_security_group_egress_rule.rds_allow_egress_all[0]
}

# Making the database optional adds an index to these previously uncounted resources.
moved {
  from = aws_db_instance.main
  to   = aws_db_instance.main[0]
}

moved {
  from = random_id.snapshot_suffix
  to   = random_id.snapshot_suffix[0]
}

moved {
  from = aws_db_parameter_group.main
  to   = aws_db_parameter_group.main[0]
}

moved {
  from = aws_secretsmanager_secret_version.database_secret
  to   = aws_secretsmanager_secret_version.database_secret[0]
}

moved {
  from = aws_secretsmanager_secret.database_secret
  to   = aws_secretsmanager_secret.database_secret[0]
}

moved {
  from = aws_secretsmanager_secret.database_url
  to   = aws_secretsmanager_secret.database_url[0]
}

moved {
  from = aws_secretsmanager_secret_version.database_url
  to   = aws_secretsmanager_secret_version.database_url[0]
}
