resource "aws_launch_template" "brainstore_automation_writer" {
  count                  = local.has_automation_writer_nodes ? 1 : 0
  name                   = "${var.deployment_name}-brainstore-automation-writer"
  image_id               = data.aws_ami.ubuntu_24_04.id
  instance_type          = var.automation_writer_instance_type
  key_name               = var.instance_key_pair_name
  update_default_version = true

  iam_instance_profile {
    arn = var.instance_profile_arn
  }

  vpc_security_group_ids = [var.brainstore_instance_security_group_id]

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 200
      volume_type           = "gp3"
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      delete_on_termination = true
    }
  }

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
    aws_region                                    = data.aws_region.current.region
    deployment_name                               = var.deployment_name
    legacy_filesystem_tuning                      = var.legacy_filesystem_tuning
    database_secret_arn                           = var.database_secret_arn
    database_host                                 = var.database_host
    database_port                                 = var.database_port
    brainstore_port                               = var.port
    brainstore_s3_bucket                          = local.brainstore_s3_bucket_id
    lambda_responses_bucket_id                    = local.lambda_responses_bucket_id
    code_bundle_bucket_id                         = local.code_bundle_bucket_id
    brainstore_locks_s3_path                      = trimprefix(var.locks_s3_path, "/")
    license_key_secret_arn                        = var.license_key_secret_arn
    license_key_secret_version                    = var.license_key_secret_version
    brainstore_version_override                   = var.version_override == null ? "" : var.version_override
    brainstore_release_version                    = local.brainstore_release_version
    cloudwatch_asg_metrics                        = true
    cloudwatch_statsd_address                     = (var.automation_writer_queue_autoscaling || local.writer_scaling) ? local.statsd_endpoint : ""
    monitoring_telemetry                          = var.monitoring_telemetry
    is_dedicated_reader_node                      = "false"
    is_dedicated_writer_node                      = "true"
    extra_env_vars                                = merge(local.brainstore_default_env_vars, local.brainstore_automation_writer_extra_env_vars, local.writer_metrics_env)
    extra_secrets                                 = local.extra_secret_fetches
    internal_observability_api_key_secret_arn     = var.internal_observability_api_key_secret_arn
    internal_observability_api_key_secret_version = var.internal_observability_api_key_secret_version
    internal_observability_env_name               = var.internal_observability_env_name
    internal_observability_region                 = var.internal_observability_region
    datadog_agent_container_logs                  = module.datadog_agent_telemetry["automation_writer"].container_logs
    datadog_agent_otlp_env_vars                   = module.datadog_agent_telemetry["automation_writer"].otlp_env_vars
    function_secret_arn                           = local.function_secret_arn
    service_token_secret_arn                      = var.service_token_secret_arn
    custom_ca_bundle_secret_arn                   = var.custom_ca_bundle_secret_arn == null ? "" : var.custom_ca_bundle_secret_arn
    custom_post_install_script                    = var.custom_post_install_script
    brainstore_cache_file_size                    = local.brainstore_automation_writer_cache_file_size
    skip_pg_for_brainstore_objects                = var.skip_pg_for_brainstore_objects
    ai_proxy_url_ssm_parameter                    = var.ai_proxy_url_ssm_parameter
    redis_url_secret_arn                          = var.redis_url_secret_arn
    redis_url_secret_version_id                   = var.redis_url_secret_version_id
  }))

  tags = merge({
    Name = "${var.deployment_name}-brainstore-automation-writer"
  }, local.common_tags)

  tag_specifications {
    resource_type = "instance"
    tags = merge({
      Name           = "${var.deployment_name}-brainstore-automation-writer"
      BrainstoreRole = "AutomationWriter"
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "volume"
    tags = merge({
      Name           = "${var.deployment_name}-brainstore-automation-writer"
      BrainstoreRole = "AutomationWriter"
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "network-interface"
    tags = merge({
      Name           = "${var.deployment_name}-brainstore-automation-writer"
      BrainstoreRole = "AutomationWriter"
    }, local.common_tags)
  }
}

resource "aws_lb" "brainstore_automation_writer" {
  count                            = local.has_automation_writer_nodes ? 1 : 0
  name                             = "${var.deployment_name}-bstr-aw"
  internal                         = true
  load_balancer_type               = "network"
  enable_cross_zone_load_balancing = true
  subnets                          = var.private_subnet_ids
  security_groups                  = [aws_security_group.brainstore_elb.id]

  lifecycle {
    create_before_destroy = true
  }

  tags = local.common_tags
}

resource "aws_lb_target_group" "brainstore_automation_writer" {
  count       = local.has_automation_writer_nodes ? 1 : 0
  name        = "${var.deployment_name}-bstr-aw"
  port        = var.port
  protocol    = "TCP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  connection_termination = true
  deregistration_delay   = 30
  health_check {
    protocol            = "TCP"
    matcher             = ""
    path                = ""
    port                = var.port
    healthy_threshold   = 3
    unhealthy_threshold = 3
    timeout             = 10
    interval            = 10
  }

  tags = local.common_tags
}

resource "aws_lb_listener" "brainstore_automation_writer" {
  count             = local.has_automation_writer_nodes ? 1 : 0
  load_balancer_arn = aws_lb.brainstore_automation_writer[0].arn
  port              = var.port
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.brainstore_automation_writer[0].arn
  }

  tags = local.common_tags
}

resource "aws_autoscaling_group" "brainstore_automation_writer" {
  count                     = local.has_automation_writer_nodes ? 1 : 0
  name_prefix               = "${var.deployment_name}-brainstore-automation-writer"
  min_size                  = local.automation_writer_min_capacity
  max_size                  = local.automation_writer_max_capacity
  desired_capacity          = local.automation_writer_min_capacity
  vpc_zone_identifier       = var.private_subnet_ids
  health_check_type         = "EBS,ELB"
  health_check_grace_period = 60
  target_group_arns         = [aws_lb_target_group.brainstore_automation_writer[0].arn]
  # Check minimum ELB readiness only at creation; updates may retain a scaled-out pool.
  min_elb_capacity = local.automation_writer_min_capacity
  # Queue autoscaling alarms compare in-service, desired, and total capacity.
  enabled_metrics = var.automation_writer_queue_autoscaling ? ["GroupInServiceInstances", "GroupDesiredCapacity", "GroupTotalInstances"] : null
  launch_template {
    id      = aws_launch_template.brainstore_automation_writer[0].id
    version = aws_launch_template.brainstore_automation_writer[0].latest_version
  }

  lifecycle {
    create_before_destroy = true
    # Target tracking owns capacity after the initial creation.
    ignore_changes = [desired_capacity]
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 100
      max_healthy_percentage = 200
    }
    triggers = ["tag"]
  }

  tag {
    key                 = "Name"
    value               = "${var.deployment_name}-brainstore-automation-writer"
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
}

resource "aws_autoscaling_policy" "brainstore_automation_writer_cpu_target" {
  count                     = local.has_automation_writer_nodes && !var.automation_writer_queue_autoscaling ? 1 : 0
  name                      = "${var.deployment_name}-brainstore-automation-writer-cpu-target"
  autoscaling_group_name    = aws_autoscaling_group.brainstore_automation_writer[0].name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 900

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value     = var.automation_writer_target_cpu_utilization
    disable_scale_in = false
  }
}

resource "aws_autoscaling_policy" "brainstore_automation_writer_memory_target" {
  count                     = local.has_automation_writer_nodes && !var.automation_writer_queue_autoscaling ? 1 : 0
  name                      = "${var.deployment_name}-brainstore-automation-writer-memory-target"
  autoscaling_group_name    = aws_autoscaling_group.brainstore_automation_writer[0].name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 900

  target_tracking_configuration {
    customized_metric_specification {
      # Match the existing CloudWatch agent's renamed memory measurement.
      namespace   = "CWAgent"
      metric_name = "MemoryUtilization"
      statistic   = "Average"

      metric_dimension {
        name  = "AutoScalingGroupName"
        value = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }

    target_value     = var.automation_writer_target_memory_utilization
    disable_scale_in = false
  }
}

resource "aws_autoscaling_policy" "brainstore_automation_writer_queue_scale_out" {
  count                     = local.has_automation_writer_nodes && var.automation_writer_queue_autoscaling ? 1 : 0
  name                      = "${var.deployment_name}-brainstore-automation-writer-queue-scale-out"
  autoscaling_group_name    = aws_autoscaling_group.brainstore_automation_writer[0].name
  policy_type               = "StepScaling"
  adjustment_type           = "PercentChangeInCapacity"
  estimated_instance_warmup = 900
  metric_aggregation_type   = "Minimum"

  step_adjustment {
    metric_interval_lower_bound = 0
    scaling_adjustment          = 25
  }
}

resource "aws_cloudwatch_metric_alarm" "brainstore_automation_writer_queue_scale_out" {
  count               = local.has_automation_writer_nodes && var.automation_writer_queue_autoscaling ? 1 : 0
  alarm_name          = "${var.deployment_name}-brainstore-automation-writer-queue-scale-out"
  alarm_description   = "Add automation writer capacity when more than 30000 automation segments stay queued for 15 minutes."
  alarm_actions       = [aws_autoscaling_policy.brainstore_automation_writer_queue_scale_out[0].arn]
  comparison_operator = "GreaterThanThreshold"
  threshold           = 30000
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  treat_missing_data  = "notBreaching"
  namespace           = "CWAgent"
  metric_name         = "brainstore_automation_queued_segments"
  period              = 300
  statistic           = "Minimum"

  dimensions = {
    AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
  }

  tags = local.common_tags
}

resource "aws_cloudwatch_metric_alarm" "brainstore_automation_writer_executor_scale_out" {
  count               = local.has_automation_writer_nodes && var.automation_writer_queue_autoscaling ? 1 : 0
  alarm_name          = "${var.deployment_name}-brainstore-automation-writer-executor-scale-out"
  alarm_description   = "Add automation writer capacity when every in-service node has less than 10 percent of query executor capacity free in 10 of 15 minutes."
  alarm_actions       = [aws_autoscaling_policy.brainstore_automation_writer_queue_scale_out[0].arn]
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  evaluation_periods  = 15
  datapoints_to_alarm = 10
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "saturated"
    expression  = "IF((FILL(instances,0)>0) AND (FILL(instances,0)==FILL(desired,-1)) AND (FILL(instances,0)==FILL(total,-1)) AND (DATAPOINT_COUNT(headroom)==instances), MAX(FILL(headroom,0))<10, 0)"
    return_data = true
  }

  metric_query {
    id          = "headroom"
    expression  = "SELECT MAX(brainstore_automation_autoscaling_executor_headroom_percent) FROM CWAgent WHERE AutoScalingGroupName = '${aws_autoscaling_group.brainstore_automation_writer[0].name}' AND metric_type = 'gauge' GROUP BY instance_id"
    period      = 60
    return_data = false
  }

  metric_query {
    id          = "instances"
    return_data = false

    metric {
      namespace   = "AWS/AutoScaling"
      metric_name = "GroupInServiceInstances"
      period      = 60
      stat        = "Minimum"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  metric_query {
    id          = "desired"
    return_data = false

    metric {
      namespace   = "AWS/AutoScaling"
      metric_name = "GroupDesiredCapacity"
      period      = 60
      stat        = "Maximum"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  metric_query {
    id          = "total"
    return_data = false

    metric {
      namespace   = "AWS/AutoScaling"
      metric_name = "GroupTotalInstances"
      period      = 60
      stat        = "Maximum"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  tags = local.common_tags
}

resource "aws_autoscaling_policy" "brainstore_automation_writer_queue_scale_in" {
  count                  = local.has_automation_writer_nodes && var.automation_writer_queue_autoscaling ? 1 : 0
  name                   = "${var.deployment_name}-brainstore-automation-writer-queue-scale-in"
  autoscaling_group_name = aws_autoscaling_group.brainstore_automation_writer[0].name
  policy_type            = "SimpleScaling"
  adjustment_type        = "ChangeInCapacity"
  scaling_adjustment     = -1
  cooldown               = 900
}

resource "aws_cloudwatch_metric_alarm" "brainstore_automation_writer_queue_scale_in" {
  count               = local.has_automation_writer_nodes && var.automation_writer_queue_autoscaling ? 1 : 0
  alarm_name          = "${var.deployment_name}-brainstore-automation-writer-queue-scale-in"
  alarm_description   = "Remove one automation writer after 30 minutes when projected segment worker utilization and projected five-minute average utilization of the busiest query executor pool both stay below 70 percent."
  alarm_actions       = [aws_autoscaling_policy.brainstore_automation_writer_queue_scale_in[0].arn]
  comparison_operator = "LessThanThreshold"
  threshold           = 70
  evaluation_periods  = 6
  datapoints_to_alarm = 6
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "eligible"
    expression  = "(FILL(instances,0)>1) AND (FILL(instances,0)==FILL(desired,-1)) AND (FILL(instances,0)==FILL(total,-1)) AND (FILL(reports,0)>=4*FILL(instances,0)) AND (DATAPOINT_COUNT(headroom)>0)"
    return_data = false
  }

  metric_query {
    id          = "segment_utilization"
    expression  = "FILL(utilization,100)"
    return_data = false
  }

  metric_query {
    id          = "query_utilization"
    expression  = "100-MIN(FILL(headroom,100))"
    return_data = false
  }

  metric_query {
    id          = "projected"
    expression  = "IF(eligible,MAX([segment_utilization,query_utilization])*instances/(instances-1),100)"
    return_data = true
  }

  metric_query {
    id          = "headroom"
    expression  = "SELECT AVG(brainstore_automation_autoscaling_executor_headroom_percent) FROM CWAgent WHERE AutoScalingGroupName = '${aws_autoscaling_group.brainstore_automation_writer[0].name}' AND metric_type = 'gauge' GROUP BY instance_id"
    period      = 300
    return_data = false
  }

  metric_query {
    id          = "utilization"
    return_data = false

    metric {
      namespace   = "CWAgent"
      metric_name = "brainstore_automation_autoscaling_utilization"
      period      = 300
      stat        = "Average"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  metric_query {
    id          = "reports"
    return_data = false

    metric {
      namespace   = "CWAgent"
      metric_name = "brainstore_automation_autoscaling_utilization"
      period      = 300
      stat        = "SampleCount"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  metric_query {
    id          = "instances"
    return_data = false

    metric {
      namespace   = "AWS/AutoScaling"
      metric_name = "GroupInServiceInstances"
      period      = 300
      stat        = "Minimum"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  metric_query {
    id          = "desired"
    return_data = false

    metric {
      namespace   = "AWS/AutoScaling"
      metric_name = "GroupDesiredCapacity"
      period      = 300
      stat        = "Maximum"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  metric_query {
    id          = "total"
    return_data = false

    metric {
      namespace   = "AWS/AutoScaling"
      metric_name = "GroupTotalInstances"
      period      = 300
      stat        = "Maximum"
      dimensions = {
        AutoScalingGroupName = aws_autoscaling_group.brainstore_automation_writer[0].name
      }
    }
  }

  tags = local.common_tags
}
