# A stopped application cannot pass the serving ASG's ELB health checks.
# Boot independently so neither a health check nor a refresh can replace it.
locals {
  inspection_tags = merge(local.common_tags, {
    Name           = "${var.deployment_name}-brainstore-inspection"
    BrainstoreRole = "Inspection"
  })
  inspection_user_data = var.enable_inspection_instance ? templatefile("${path.module}/templates/user_data.sh.tpl", merge(local.regular_node_config, {
    inspection_only = true
  })) : null
}

resource "aws_instance" "inspection" {
  count = var.enable_inspection_instance ? 1 : 0

  ami                         = data.aws_ami.ubuntu_24_04.id
  instance_type               = var.instance_type
  subnet_id                   = var.private_subnet_ids[0]
  associate_public_ip_address = false
  vpc_security_group_ids      = [var.brainstore_instance_security_group_id]
  iam_instance_profile        = basename(var.instance_profile_arn)
  user_data_base64            = base64gzip(local.inspection_user_data)
  user_data_replace_on_change = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  root_block_device {
    volume_size           = 200
    volume_type           = "gp3"
    encrypted             = true
    kms_key_id            = var.kms_key_arn
    delete_on_termination = true
    tags                  = local.inspection_tags
  }

  tags = local.inspection_tags
}
