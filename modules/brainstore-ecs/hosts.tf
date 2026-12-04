data "aws_ssm_parameter" "ecs_ami" {
  name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended/image_id"
}

resource "aws_launch_template" "host" {
  name                   = local.name
  image_id               = nonsensitive(data.aws_ssm_parameter.ecs_ami.value)
  instance_type          = var.instance_type
  update_default_version = true

  iam_instance_profile {
    arn = aws_iam_instance_profile.host.arn
  }

  vpc_security_group_ids = [
    aws_security_group.host.id,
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

  # Hop limit 1 keeps bridge-mode containers off IMDS and the host role.
  # Brainstore and the Datadog agent use host networking, so they still read
  # EC2 metadata and tags.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  monitoring {
    enabled = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/user_data.sh.tpl", {
    cache_dir    = local.cache_dir
    cluster_name = aws_ecs_cluster.this.name
  }))

  tags = merge({
    Name = local.name
  }, local.common_tags)

  tag_specifications {
    resource_type = "instance"
    tags = merge({
      Name           = local.name
      BrainstoreRole = local.brainstore_role_tag
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "volume"
    tags = merge({
      Name           = local.name
      BrainstoreRole = local.brainstore_role_tag
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "network-interface"
    tags = merge({
      Name           = local.name
      BrainstoreRole = local.brainstore_role_tag
    }, local.common_tags)
  }
}

# ECS managed scaling owns the desired capacity. A rolling deployment starts
# each new task on a new host, so the ASG allows twice the task maximum.
resource "aws_autoscaling_group" "host" {
  name                  = local.name
  min_size              = 0
  max_size              = var.max_count * 2
  vpc_zone_identifier   = var.private_subnet_ids
  health_check_type     = "EC2"
  protect_from_scale_in = true
  # Once the capacity provider is gone, nothing lifts scale-in protection, so
  # deleting the ASG would wait on the protected hosts.
  force_delete = true

  launch_template {
    id      = aws_launch_template.host.id
    version = aws_launch_template.host.latest_version
  }

  # A new launch template version (e.g. a new ECS AMI) replaces running hosts.
  # Managed draining moves their tasks to new hosts first.
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage       = 100
      max_healthy_percentage       = 200
      scale_in_protected_instances = "Refresh"
      skip_matching                = true
    }
  }

  tag {
    key                 = "Name"
    value               = local.name
    propagate_at_launch = true
  }

  tag {
    key                 = "BrainstoreRole"
    value               = local.brainstore_role_tag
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

resource "aws_ecs_capacity_provider" "host" {
  name = local.name

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.host.arn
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
    Name = local.name
  }, local.common_tags)
}

# The fleet owns its cluster, so this is the cluster's only capacity provider
# association.
resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = [aws_ecs_capacity_provider.host.name]

  default_capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.host.name
    weight            = 1
  }
}
