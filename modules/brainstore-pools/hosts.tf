data "aws_ssm_parameter" "ecs_ami" {
  name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended/image_id"
}

# One launch template for all sizes. Each size ASG overrides the instance type.
resource "aws_launch_template" "pool_host" {
  name                   = "${var.deployment_name}-brainstore-pool-host"
  image_id               = nonsensitive(data.aws_ssm_parameter.ecs_ami.value)
  update_default_version = true

  iam_instance_profile {
    arn = aws_iam_instance_profile.pool_host.arn
  }

  vpc_security_group_ids = [
    aws_security_group.pool_host.id,
    var.brainstore_instance_security_group_id,
  ]

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 200
      volume_type           = "gp3"
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      delete_on_termination = true
    }
  }

  # Brainstore uses host networking, so the hop limit doesn't apply to it: it
  # reads EC2 metadata and tags as the Brainstore EC2 readers do.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  monitoring {
    enabled = true
  }

  # Same host setup as the fleet; pools have their own cluster, so no instance attribute.
  user_data = base64gzip(templatefile("${path.module}/../brainstore-ecs/templates/user_data.sh.tpl", {
    backlog_agent            = var.ecs_backlog_namespace == null ? "" : templatefile("${path.module}/../brainstore-ec2/templates/ecs-backlog.sh.tpl", { namespace = var.ecs_backlog_namespace })
    cache_dir                = local.cache_dir
    cluster_name             = aws_ecs_cluster.pools.name
    instance_attributes_line = ""
  }))

  tags = merge({
    Name = "${var.deployment_name}-brainstore-pool-host"
  }, local.common_tags)

  tag_specifications {
    resource_type = "instance"
    tags = merge({
      Name           = "${var.deployment_name}-brainstore-pool-host"
      BrainstoreRole = "ReaderPool"
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "volume"
    tags = merge({
      Name           = "${var.deployment_name}-brainstore-pool-host"
      BrainstoreRole = "ReaderPool"
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "network-interface"
    tags = merge({
      Name           = "${var.deployment_name}-brainstore-pool-host"
      BrainstoreRole = "ReaderPool"
    }, local.common_tags)
  }
}

# ECS managed scaling owns the desired capacity. Pools start at zero hosts.
resource "aws_autoscaling_group" "pool_host" {
  for_each = local.sizes

  name                  = "${var.deployment_name}-brainstore-pool-${each.key}"
  min_size              = 0
  max_size              = var.max_instances_per_size
  vpc_zone_identifier   = var.private_subnet_ids
  health_check_type     = "EC2"
  protect_from_scale_in = true
  # Once the capacity provider is gone, nothing lifts scale-in protection, so
  # deleting the ASG would wait on the protected hosts.
  force_delete = true

  # A new launch template version (e.g. a new ECS AMI) replaces running hosts.
  # Managed draining moves their tasks to new hosts first. Same as
  # modules/brainstore-ecs.
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage       = 100
      max_healthy_percentage       = 200
      scale_in_protected_instances = "Refresh"
      skip_matching                = true
    }
  }

  mixed_instances_policy {
    launch_template {
      launch_template_specification {
        launch_template_id = aws_launch_template.pool_host.id
        version            = aws_launch_template.pool_host.latest_version
      }

      override {
        instance_type = each.value.instance_type
      }
    }
  }

  tag {
    key                 = "Name"
    value               = "${var.deployment_name}-brainstore-pool-${each.key}"
    propagate_at_launch = true
  }

  tag {
    key                 = "BrainstoreSize"
    value               = each.value.label
    propagate_at_launch = true
  }

  # Required on ASGs that back an ECS capacity provider.
  tag {
    key                 = "AmazonECSManaged"
    value               = "true"
    propagate_at_launch = true
  }

  dynamic "tag" {
    for_each = local.common_tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    ignore_changes = [desired_capacity]
  }
}

resource "aws_ecs_capacity_provider" "pool_host" {
  for_each = local.sizes

  # api-ts derives this name: <cluster>-brainstore-<size>.
  name = "${local.cluster_name}-brainstore-${each.key}"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.pool_host[each.key].arn
    managed_termination_protection = "ENABLED"
    managed_draining               = "ENABLED"

    managed_scaling {
      status                    = "ENABLED"
      target_capacity           = 100
      instance_warmup_period    = 300
      minimum_scaling_step_size = 1
      maximum_scaling_step_size = 10000
    }
  }

  tags = merge({
    Name = "${local.cluster_name}-brainstore-${each.key}"
  }, local.common_tags)
}

# No default strategy: api-ts sets each pool service's capacity provider.
resource "aws_ecs_cluster_capacity_providers" "pools" {
  cluster_name       = aws_ecs_cluster.pools.name
  capacity_providers = [for size in keys(local.sizes) : aws_ecs_capacity_provider.pool_host[size].name]
}
