locals {
  common_tags = merge({
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
}

resource "aws_ecs_cluster" "dataplane" {
  name = var.deployment_name

  configuration {
    execute_command_configuration {
      kms_key_id = var.kms_key_arn
      logging    = var.diagnostics_transcript_log_group_name == null ? "DEFAULT" : "OVERRIDE"

      dynamic "log_configuration" {
        for_each = var.diagnostics_transcript_log_group_name == null ? [] : [var.diagnostics_transcript_log_group_name]
        content {
          cloud_watch_log_group_name     = log_configuration.value
          cloud_watch_encryption_enabled = false
        }
      }
    }

    managed_storage_configuration {
      kms_key_id                           = var.kms_key_arn
      fargate_ephemeral_storage_kms_key_id = var.kms_key_arn
    }
  }

  setting {
    name  = "containerInsights"
    value = var.container_insights
  }

  tags = merge({
    Name = var.deployment_name
  }, local.common_tags)
}

# ECS allows one capacity provider association per cluster, and it replaces
# the cluster's whole list: any provider not in var.capacity_providers is
# removed, including ones attached outside Terraform. Add every EC2 fleet in
# this cluster here. No default strategy: the Fargate services set their
# launch type.
resource "aws_ecs_cluster_capacity_providers" "dataplane" {
  count = length(var.capacity_providers) > 0 ? 1 : 0

  cluster_name       = aws_ecs_cluster.dataplane.name
  capacity_providers = var.capacity_providers
}
