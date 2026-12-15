locals {
  writer_permit_autoscaling = local.has_writer_nodes && var.enable_writer_permit_autoscaling
  writer_scaling_asg        = one(aws_autoscaling_group.brainstore_writer[*].name)
  writer_merge_threshold    = 400

  # The shared backfill collector can report from any Brainstore pool.
  writer_merge_metrics = {
    for index, asg_name in concat(
      aws_autoscaling_group.brainstore_writer[*].name,
      aws_autoscaling_group.brainstore[*].name,
      aws_autoscaling_group.brainstore_fast_reader[*].name,
      aws_autoscaling_group.brainstore_automation_writer[*].name,
      ) : "merge_${index}" => {
      name      = "brainstore_backfill_merge_loop_segments"
      namespace = "CWAgent"
      asg_name  = asg_name
      statistic = "Maximum"
    }
  }

  writer_queue_metric = {
    name      = "brainstore_backfill_compaction_queue_size"
    namespace = "CWAgent"
    asg_name  = local.writer_scaling_asg
    statistic = "Maximum"
  }
  writer_available_permits_metric = {
    name      = "brainstore_limits_max_concurrent_compactions_available_permits"
    namespace = "CWAgent"
    asg_name  = local.writer_scaling_asg
    statistic = "Average"
  }

  writer_scale_in_metrics = merge(local.writer_merge_metrics, {
    available = local.writer_available_permits_metric
    reports   = merge(local.writer_available_permits_metric, { statistic = "SampleCount" })
    queue     = merge(local.writer_queue_metric, { statistic = "Average" })
    capacity = {
      name      = "brainstore_indexing_permits_capacity"
      namespace = "CWAgent"
      asg_name  = local.writer_scaling_asg
      statistic = "Average"
    }
    instances = {
      name      = "GroupInServiceInstances"
      namespace = "AWS/AutoScaling"
      asg_name  = local.writer_scaling_asg
      statistic = "Minimum"
    }
    desired = {
      name      = "GroupDesiredCapacity"
      namespace = "AWS/AutoScaling"
      asg_name  = local.writer_scaling_asg
      statistic = "Maximum"
    }
  })
}

resource "aws_autoscaling_policy" "brainstore_writer_queue_scale_out" {
  count                     = local.writer_permit_autoscaling ? 1 : 0
  name                      = "${var.deployment_name}-brainstore-writer-queue-scale-out"
  autoscaling_group_name    = local.writer_scaling_asg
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

resource "aws_cloudwatch_metric_alarm" "brainstore_writer_queue_scale_out" {
  count               = local.writer_permit_autoscaling ? 1 : 0
  alarm_name          = "${var.deployment_name}-brainstore-writer-queue-scale-out"
  alarm_description   = "Add writer capacity when compaction work queues or merge backlog exceeds its limit in 3 of 5 minutes."
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_autoscaling_policy.brainstore_writer_queue_scale_out[0].arn]
  tags                = local.common_tags

  metric_query {
    id          = "backlogged"
    expression  = "(FILL(queue,0)>0) OR (MAX([${join(",", [for id in keys(local.writer_merge_metrics) : "FILL(${id},0)"])}])>${local.writer_merge_threshold})"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = merge(local.writer_merge_metrics, { queue = local.writer_queue_metric })
    content {
      id = metric_query.key
      metric {
        metric_name = metric_query.value.name
        namespace   = metric_query.value.namespace
        period      = 60
        stat        = metric_query.value.statistic
        dimensions  = { AutoScalingGroupName = metric_query.value.asg_name }
      }
    }
  }
}

resource "aws_autoscaling_policy" "brainstore_writer_permit_scale_in" {
  count                  = local.writer_permit_autoscaling ? 1 : 0
  name                   = "${var.deployment_name}-brainstore-writer-permit-scale-in"
  autoscaling_group_name = local.writer_scaling_asg
  policy_type            = "SimpleScaling"
  adjustment_type        = "ChangeInCapacity"
  scaling_adjustment     = -1
  cooldown               = 900
}

resource "aws_cloudwatch_metric_alarm" "brainstore_writer_permit_scale_in" {
  count               = local.writer_permit_autoscaling ? 1 : 0
  alarm_name          = "${var.deployment_name}-brainstore-writer-permit-scale-in"
  alarm_description   = "Remove one writer after 30 minutes with an average queue below one and projected indexing permit utilization below 70 percent."
  comparison_operator = "LessThanThreshold"
  threshold           = 70
  evaluation_periods  = 6
  datapoints_to_alarm = 6
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_autoscaling_policy.brainstore_writer_permit_scale_in[0].arn]
  tags                = local.common_tags

  metric_query {
    id         = "merge_backlog"
    expression = "MAX([${join(",", [for id in keys(local.writer_merge_metrics) : "FILL(FILL(${id},REPEAT),-1)"])}])"
  }

  metric_query {
    id         = "eligible"
    expression = "(FILL(instances,0)>1) AND (FILL(instances,0)==FILL(desired,-1)) AND (FILL(reports,0)>=4*FILL(instances,0)) AND (FILL(queue,1)<1) AND (merge_backlog>=0) AND (merge_backlog<=${local.writer_merge_threshold}) AND (FILL(capacity,0)>0)"
  }

  metric_query {
    id          = "utilization"
    expression  = "IF(eligible,100*(capacity-FILL(available,0))/capacity*instances/(instances-1),100)"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = local.writer_scale_in_metrics
    content {
      id = metric_query.key
      metric {
        metric_name = metric_query.value.name
        namespace   = metric_query.value.namespace
        period      = 300
        stat        = metric_query.value.statistic
        dimensions  = { AutoScalingGroupName = metric_query.value.asg_name }
      }
    }
  }
}
