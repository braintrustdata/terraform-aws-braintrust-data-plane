locals {
  writer_scaling     = var.writer_backlog_autoscaling != null
  writer_metrics_env = local.writer_scaling ? { BRAINSTORE_STATSD_ENDPOINT = local.statsd_endpoint } : {}
  writer_group       = one(aws_autoscaling_group.brainstore_writer[*].name)

  # Any pool can win the Redis collection window. Only regular writers supply permits.
  backlog_groups = merge(
    { writer = local.writer_group, reader = aws_autoscaling_group.brainstore.name },
    local.has_fast_reader_nodes ? { fast_reader = aws_autoscaling_group.brainstore_fast_reader[0].name } : {},
    local.has_automation_writer_nodes ? { automation_writer = aws_autoscaling_group.brainstore_automation_writer[0].name } : {},
    var.ecs_backlog_namespace != null ? { ecs = null } : {},
  )
}

resource "aws_autoscaling_policy" "writer_backlog_out" {
  count                     = local.writer_scaling ? 1 : 0
  name                      = "${var.deployment_name}-brainstore-writer-backlog-out"
  autoscaling_group_name    = local.writer_group
  policy_type               = "StepScaling"
  adjustment_type           = "PercentChangeInCapacity"
  min_adjustment_magnitude  = 1
  estimated_instance_warmup = 300
  metric_aggregation_type   = "Maximum"

  step_adjustment {
    metric_interval_lower_bound = 0
    scaling_adjustment          = 25
  }
}

resource "aws_autoscaling_policy" "writer_backlog_in" {
  count                  = local.writer_scaling ? 1 : 0
  name                   = "${var.deployment_name}-brainstore-writer-backlog-in"
  autoscaling_group_name = local.writer_group
  policy_type            = "SimpleScaling"
  adjustment_type        = "ChangeInCapacity"
  scaling_adjustment     = -1
  cooldown               = 900
}

resource "aws_cloudwatch_metric_alarm" "writer_backlog" {
  for_each = local.writer_scaling ? toset(["in", "out"]) : toset([])

  alarm_name          = "${var.deployment_name}-brainstore-writer-backlog-${each.key}"
  alarm_description   = each.key == "out" ? "Add 25% writer capacity when uncompacted segments per permit exceed the threshold in two of three five-minute periods." : "Remove one writer after 15 minutes below two thirds of the threshold on the remaining writers and two hours without a desired capacity increase."
  alarm_actions       = each.key == "out" ? [aws_autoscaling_policy.writer_backlog_out[0].arn] : [aws_autoscaling_policy.writer_backlog_in[0].arn]
  comparison_operator = each.key == "out" ? "GreaterThanThreshold" : "LessThanThreshold"
  threshold           = var.writer_backlog_autoscaling.scale_out_threshold
  evaluation_periods  = each.key == "out" ? 3 : 24
  datapoints_to_alarm = each.key == "out" ? 2 : 24
  treat_missing_data  = "notBreaching"
  tags                = local.common_tags

  dynamic "metric_query" {
    for_each = local.backlog_groups
    iterator = pool
    content {
      id          = "segments_${pool.key}"
      return_data = false
      metric {
        namespace   = pool.key == "ecs" ? var.ecs_backlog_namespace : "CWAgent"
        metric_name = "brainstore_backfill_num_uncompacted_segments"
        dimensions  = pool.key == "ecs" ? {} : { AutoScalingGroupName = pool.value }
        period      = 300
        stat        = "Maximum"
      }
    }
  }

  metric_query {
    id          = "uncompacted"
    expression  = "MAX(FILL(METRICS(\"segments_\"),-1))"
    return_data = false
  }

  metric_query {
    id          = "permits_per_writer"
    return_data = false
    metric {
      namespace   = "CWAgent"
      metric_name = "brainstore_limits_max_concurrent_compactions_capacity"
      dimensions  = { AutoScalingGroupName = local.writer_group }
      period      = 300
      stat        = "Average"
    }
  }

  metric_query {
    id          = "instances"
    return_data = false
    metric {
      namespace   = "AWS/AutoScaling"
      metric_name = "GroupInServiceInstances"
      dimensions  = { AutoScalingGroupName = local.writer_group }
      period      = 300
      stat        = each.key == "out" ? "Maximum" : "Minimum"
    }
  }

  dynamic "metric_query" {
    for_each = each.key == "in" ? [1] : []
    content {
      id          = "desired"
      return_data = false
      metric {
        namespace   = "AWS/AutoScaling"
        metric_name = "GroupDesiredCapacity"
        dimensions  = { AutoScalingGroupName = local.writer_group }
        period      = 300
        stat        = "Maximum"
      }
    }
  }

  # Only the last three periods test projected load. All 24 must have stable or declining desired capacity.
  dynamic "metric_query" {
    for_each = each.key == "in" ? {
      projected = "IF((FILL(instances,0)>1) AND (FILL(instances,0)==FILL(desired,-1)) AND (FILL(permits_per_writer,0)>0) AND (uncompacted>=0),1.5*uncompacted/(permits_per_writer*(instances-1)),1000000)"
      recent    = "EPOCH(desired)>MAX(EPOCH(desired))-900"
    } : {}
    content {
      id          = metric_query.key
      expression  = metric_query.value
      return_data = false
    }
  }

  metric_query {
    id          = "backlog_per_permit"
    return_data = true
    expression  = each.key == "out" ? "IF((FILL(instances,0)>0) AND (FILL(permits_per_writer,0)>0) AND (uncompacted>=0),uncompacted/(permits_per_writer*instances),0)" : "IF((FILL(desired,0)>0) AND (FILL(DIFF(desired),1)<=0),recent*projected,1000000)"
  }
}
