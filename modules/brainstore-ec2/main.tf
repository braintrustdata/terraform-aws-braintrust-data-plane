locals {
  brainstore_release_version = jsondecode(file("${path.module}/VERSIONS.json"))["brainstore"]
  function_secret_arn        = var.function_secret_arn == null ? var.service_token_secret_arn : var.function_secret_arn
  common_tags = merge(var.custom_tags, {
    BraintrustDeploymentName = var.deployment_name
  })

  architecture     = data.aws_ec2_instance_type.brainstore.supported_architectures[0]
  has_writer_nodes = var.writer_instance_count > 0
  # Reader autoscaling is opt-in. Unset bounds keep the fixed instance_count pool.
  reader_autoscaling_enabled = var.reader_min_capacity != null
  # Preserve legacy bounds when explicit autoscaling capacities are not supplied.
  automation_writer_min_capacity = coalesce(var.automation_writer_min_capacity, var.automation_writer_instance_count)
  automation_writer_max_capacity = coalesce(var.automation_writer_max_capacity, local.automation_writer_min_capacity * 2)
  has_automation_writer_nodes    = local.automation_writer_min_capacity > 0
  has_fast_reader_nodes          = var.fast_reader_instance_count > 0
  # The Datadog agent's DogStatsD listener owns 8125 when internal observability is on.
  automation_writer_statsd_endpoint = "127.0.0.1:8135"
  # Extract bucket ID from ARN (format: arn:aws:s3:::bucket-name)
  brainstore_s3_bucket_id    = split(":::", var.brainstore_s3_bucket_arn)[1]
  lambda_responses_bucket_id = split(":::", var.lambda_responses_s3_bucket_arn)[1]
  code_bundle_bucket_id      = split(":::", var.code_bundle_s3_bucket_arn)[1]
  # Calculate cache file size from ephemeral storage (total_instance_storage is in GB)
  # If total_instance_storage is 0 or null, instances won't have ephemeral storage
  # The user_data script already validates ephemeral device exists, so this should always be > 0 for valid instance types
  # Postconditions on the data sources guarantee total_instance_storage is non-null

  # Use provided override if set, otherwise auto-calculate 90% of ephemeral storage, or 50% for writers
  brainstore_cache_file_size             = var.cache_file_size_reader != null ? var.cache_file_size_reader : "${floor(data.aws_ec2_instance_type.brainstore.total_instance_storage * 0.9)}gb"
  brainstore_fast_reader_cache_file_size = var.cache_file_size_fast_reader != null ? var.cache_file_size_fast_reader : "${floor(data.aws_ec2_instance_type.brainstore_fast_reader.total_instance_storage * 0.9)}gb"
  brainstore_writer_cache_file_size      = var.cache_file_size_writer != null ? var.cache_file_size_writer : "${floor(data.aws_ec2_instance_type.brainstore_writer.total_instance_storage * 0.5)}gb"
  brainstore_automation_writer_cache_file_size = local.has_automation_writer_nodes ? (
    var.cache_file_size_automation_writer != null ? var.cache_file_size_automation_writer : "${floor(data.aws_ec2_instance_type.brainstore_automation_writer[0].total_instance_storage * 0.75)}gb"
  ) : null

  brainstore_default_env_vars = merge(
    var.braintrust_api_url != null ? { BRAINTRUST_API_URL = var.braintrust_api_url } : {},
    var.internal_observability_enabled ? { BRAINSTORE_OTLP_TELEMETRY = "metrics" } : {},
  )

  # Automation writers handle automations. Other writer-capable nodes handle
  # every writer loop except automations while the automation-writer pool is on.
  brainstore_writer_extra_env_vars = local.has_automation_writer_nodes ? merge(var.extra_env_vars_writer, {
    BRAINSTORE_WRITER_LOOP_CONFIG = "exclude:automations"
  }) : var.extra_env_vars_writer
  brainstore_automation_writer_extra_env_vars = merge(var.extra_env_vars_automation_writer, {
    BRAINSTORE_WRITER_LOOP_CONFIG = "include:automations"
    }, var.automation_writer_queue_autoscaling ? {
    BRAINSTORE_AUTOMATION_QUEUE_METRICS = "cloudwatch"
    BRAINSTORE_STATSD_ENDPOINT          = local.automation_writer_statsd_endpoint
  } : {})
  brainstore_reader_writer_extra_env_vars = local.has_automation_writer_nodes && !local.has_writer_nodes ? merge(var.extra_env_vars, {
    BRAINSTORE_WRITER_LOOP_CONFIG = "exclude:automations"
  }) : var.extra_env_vars
}

module "datadog_agent_telemetry" {
  source = "../datadog-agent-telemetry"
  for_each = {
    reader            = local.brainstore_reader_writer_extra_env_vars
    writer            = local.brainstore_writer_extra_env_vars
    fast_reader       = var.extra_env_vars_fast_reader
    automation_writer = local.brainstore_automation_writer_extra_env_vars
  }

  env_vars = var.internal_observability_enabled ? merge({ BRAINSTORE_CONTROL_PLANE_TELEMETRY = var.monitoring_telemetry }, local.brainstore_default_env_vars, each.value) : {}
}

resource "aws_launch_template" "brainstore" {
  name                   = "${var.deployment_name}-brainstore"
  image_id               = data.aws_ami.ubuntu_24_04.id
  instance_type          = var.instance_type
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
    aws_region                  = data.aws_region.current.region
    deployment_name             = var.deployment_name
    legacy_filesystem_tuning    = var.legacy_filesystem_tuning
    database_secret_arn         = var.database_secret_arn
    database_host               = var.database_host
    database_port               = var.database_port
    redis_url_secret_arn        = var.redis_url_secret_arn
    redis_url_secret_version_id = var.redis_url_secret_version_id
    brainstore_port             = var.port
    brainstore_s3_bucket        = local.brainstore_s3_bucket_id
    lambda_responses_bucket_id  = local.lambda_responses_bucket_id
    code_bundle_bucket_id       = local.code_bundle_bucket_id
    brainstore_locks_s3_path    = trimprefix(var.locks_s3_path, "/")
    license_key_secret_arn      = var.license_key_secret_arn
    license_key_secret_version  = var.license_key_secret_version
    brainstore_version_override = var.version_override == null ? "" : var.version_override
    brainstore_release_version  = local.brainstore_release_version
    cloudwatch_asg_metrics      = false
    cloudwatch_statsd_address   = ""
    monitoring_telemetry        = var.monitoring_telemetry
    # Important note: if there are no dedicated writer nodes, this node serves as a read/writer node
    is_dedicated_reader_node                      = local.has_writer_nodes ? "true" : "false"
    is_dedicated_writer_node                      = "false"
    extra_env_vars                                = merge(local.brainstore_default_env_vars, local.brainstore_reader_writer_extra_env_vars)
    internal_observability_api_key_secret_arn     = var.internal_observability_api_key_secret_arn
    internal_observability_api_key_secret_version = var.internal_observability_api_key_secret_version
    internal_observability_env_name               = var.internal_observability_env_name
    internal_observability_region                 = var.internal_observability_region
    datadog_agent_container_logs                  = module.datadog_agent_telemetry["reader"].container_logs
    datadog_agent_otlp_env_vars                   = module.datadog_agent_telemetry["reader"].otlp_env_vars
    function_secret_arn                           = local.function_secret_arn
    service_token_secret_arn                      = var.service_token_secret_arn
    custom_ca_bundle_secret_arn                   = var.custom_ca_bundle_secret_arn == null ? "" : var.custom_ca_bundle_secret_arn
    custom_post_install_script                    = var.custom_post_install_script
    brainstore_cache_file_size                    = local.brainstore_cache_file_size
    skip_pg_for_brainstore_objects                = var.skip_pg_for_brainstore_objects
    ai_proxy_url_ssm_parameter                    = var.ai_proxy_url_ssm_parameter
  }))

  tags = merge({
    Name = "${var.deployment_name}-brainstore"
  }, local.common_tags)

  tag_specifications {
    resource_type = "instance"
    tags = merge({
      Name           = local.has_writer_nodes ? "${var.deployment_name}-brainstore-reader" : "${var.deployment_name}-brainstore"
      BrainstoreRole = local.has_writer_nodes ? "Reader" : "ReaderWriter"
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "volume"
    tags = merge({
      Name           = local.has_writer_nodes ? "${var.deployment_name}-brainstore-reader" : "${var.deployment_name}-brainstore"
      BrainstoreRole = local.has_writer_nodes ? "Reader" : "ReaderWriter"
    }, local.common_tags)
  }

  tag_specifications {
    resource_type = "network-interface"
    tags = merge({
      Name           = local.has_writer_nodes ? "${var.deployment_name}-brainstore-reader" : "${var.deployment_name}-brainstore"
      BrainstoreRole = local.has_writer_nodes ? "Reader" : "ReaderWriter"
    }, local.common_tags)
  }
}

resource "aws_lb" "brainstore" {
  name                             = "${var.deployment_name}-brainstore"
  internal                         = true
  load_balancer_type               = "network"
  enable_cross_zone_load_balancing = true
  subnets                          = var.private_subnet_ids
  security_groups                  = [aws_security_group.brainstore_elb.id]

  lifecycle {
    # Changing security groups requires a new NLB.
    create_before_destroy = true
  }

  tags = local.common_tags
}

resource "aws_lb_target_group" "brainstore" {
  name        = "${var.deployment_name}-brainstore"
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

resource "aws_lb_listener" "brainstore" {
  load_balancer_arn = aws_lb.brainstore.arn
  port              = var.port
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.brainstore.arn
  }
  tags = local.common_tags
}

# With reader autoscaling, Terraform leaves desired capacity to target tracking.
resource "aws_autoscaling_group" "brainstore" {
  name_prefix         = "${var.deployment_name}-brainstore"
  min_size            = local.reader_autoscaling_enabled ? var.reader_min_capacity : var.instance_count
  max_size            = local.reader_autoscaling_enabled ? var.reader_max_capacity : var.instance_count * 2
  desired_capacity    = local.reader_autoscaling_enabled ? null : var.instance_count
  vpc_zone_identifier = var.private_subnet_ids
  health_check_type   = "EBS,ELB"
  # This is essentially the expected boot and setup time of the instance.
  # If too low, the ASG may terminate the instance before it has a chance to boot.
  health_check_grace_period = 60
  target_group_arns         = [aws_lb_target_group.brainstore.arn]
  wait_for_elb_capacity     = local.reader_autoscaling_enabled ? var.reader_min_capacity : var.instance_count
  launch_template {
    id      = aws_launch_template.brainstore.id
    version = aws_launch_template.brainstore.latest_version
  }

  lifecycle {
    # If this ever has to be replaced, we want a new ASG to be created before the old one is terminated.
    create_before_destroy = true
  }

  tag {
    key                 = "Name"
    value               = local.has_writer_nodes ? "${var.deployment_name}-brainstore-reader" : "${var.deployment_name}-brainstore"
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

# Matches the CloudFormation BrainstoreTargetTrackingPolicy.
resource "aws_autoscaling_policy" "brainstore_reader_cpu_target" {
  count                  = local.reader_autoscaling_enabled ? 1 : 0
  name                   = "${var.deployment_name}-brainstore-reader-cpu-target"
  autoscaling_group_name = aws_autoscaling_group.brainstore.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value     = var.reader_target_cpu_utilization
    disable_scale_in = false
  }
}

data "aws_ami" "ubuntu_24_04" {
  most_recent = true

  # Canonical's AWS account for official Ubuntu images.
  owners = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-*-24.04-*-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  filter {
    name   = "architecture"
    values = [local.architecture]
  }
}

data "aws_ec2_instance_type" "brainstore" {
  instance_type = var.instance_type

  lifecycle {
    postcondition {
      condition     = self.total_instance_storage != null
      error_message = "Instance type ${var.instance_type} has no local instance storage. Brainstore requires ephemeral NVMe storage for caching. Use an instance type with local storage."
    }
  }
}

data "aws_ec2_instance_type" "brainstore_writer" {
  instance_type = var.writer_instance_type

  lifecycle {
    postcondition {
      condition     = self.total_instance_storage != null
      error_message = "Writer instance type ${var.writer_instance_type} has no local instance storage. Brainstore requires ephemeral NVMe storage for caching. Use an instance type with local storage."
    }
  }
}

data "aws_ec2_instance_type" "brainstore_automation_writer" {
  count         = local.has_automation_writer_nodes ? 1 : 0
  instance_type = var.automation_writer_instance_type

  lifecycle {
    postcondition {
      condition     = self.total_instance_storage != null
      error_message = "Automation writer instance type ${var.automation_writer_instance_type} has no local instance storage. Brainstore requires ephemeral NVMe storage for caching. Use an instance type with local storage."
    }
  }
}

data "aws_ec2_instance_type" "brainstore_fast_reader" {
  instance_type = var.fast_reader_instance_type

  lifecycle {
    postcondition {
      condition     = self.total_instance_storage != null
      error_message = "Fast reader instance type ${var.fast_reader_instance_type} has no local instance storage. Brainstore requires ephemeral NVMe storage for caching. Use an instance type with local storage."
    }
  }
}

data "aws_region" "current" {}
