resource "aws_ec2_instance_connect_endpoint" "endpoint" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  subnet_id          = var.public_subnet_ids[0]
  security_group_ids = [aws_security_group.instance_connect_endpoint[0].id]
  preserve_client_ip = true

  tags = merge({
    Name = "${var.deployment_name}-instance-connect-endpoint"
  }, local.common_tags)
}
# nosemgrep
resource "aws_instance" "bastion" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  ami           = data.aws_ami.ubuntu.id
  instance_type = "t4g.medium"

  subnet_id                   = var.private_subnet_ids[0]
  vpc_security_group_ids      = [aws_security_group.bastion_ssh[0].id]
  associate_public_ip_address = false

  iam_instance_profile = aws_iam_instance_profile.bastion[0].name

  root_block_device {
    volume_size           = 50
    volume_type           = "gp3"
    encrypted             = true
    kms_key_id            = var.kms_key_arn
    delete_on_termination = true
    tags = merge({
      Name = "${var.deployment_name}-bastion-root-volume"
    }, local.common_tags)
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  user_data = templatefile("${path.module}/bastion-user-data.sh", {
    deployment_name             = var.deployment_name
    region                      = data.aws_region.current.region
    database_host               = var.database_host
    database_port               = var.database_port
    database_secret_arn         = var.database_secret_arn
    redis_url_secret_arn        = var.redis_url_secret_arn
    redis_url_secret_version_id = var.redis_url_secret_version_id
    lambda_function_arns        = var.lambda_function_arns
  })
  user_data_replace_on_change = true

  tags = merge({
    Name = "${var.deployment_name}-bastion"
  }, local.common_tags)
}

resource "aws_security_group" "bastion_ssh" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  name        = "${var.deployment_name}-bastion-ssh"
  description = "Security group for SSH access to Braintrust bastion host"
  vpc_id      = var.vpc_id

  ingress {
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.instance_connect_endpoint[0].id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({ "Name" = "${var.deployment_name}-bastion-ssh" }, local.common_tags)
}

resource "aws_security_group" "instance_connect_endpoint" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  name        = "${var.deployment_name}-instance-connect-endpoint"
  description = "Security group for EC2 Instance Connect Endpoint"
  vpc_id      = var.vpc_id

  # No ingress rules are required. Traffic to the EC2 Instance Connect Endpoint
  # originates from the AWS-managed EC2 Instance Connect Endpoint Service and is
  # allowed regardless of the endpoint security group's inbound rules. Access is
  # controlled by IAM (ec2-instance-connect:OpenTunnel), not by security groups.
  # See https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/eice-security-groups.html
  #
  # This is set to an explicit empty list rather than omitted so that Terraform
  # revokes any pre-existing ingress rule (e.g. the previous 0.0.0.0/0 SSH rule)
  # on upgraded deployments. Simply omitting the `ingress` argument would leave
  # existing managed rules in place, because the AWS provider treats ingress/
  # egress as attributes-as-blocks where absence is not a removal directive. See
  # https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group#removing-all-ingress-and-egress-rules
  ingress = []

  egress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({ "Name" = "${var.deployment_name}-instance-connect-endpoint" }, local.common_tags)
}

resource "aws_iam_role" "bastion" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  name = "${var.deployment_name}-bastion"

  assume_role_policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowEC2AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })

  permissions_boundary = var.permissions_boundary_arn

  tags = local.iam_tags
}

resource "aws_iam_instance_profile" "bastion" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  name = "${var.deployment_name}-bastion"
  role = aws_iam_role.bastion[0].name
  tags = local.iam_tags
}

resource "aws_iam_role_policy" "bastion" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  name = "bastion-permissions"
  role = aws_iam_role.bastion[0].id

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid    = "AllowDescribeInstancesAndEndpoints"
        Effect = "Allow"
        Action = [
          "ec2:DescribeInstances",
          "ec2:DescribeInstanceConnectEndpoints",
          "autoscaling:DescribeAutoScalingGroups"
        ]
        # This is unavoidable. AWS does not allow restricting Describe calls
        Resource = "*"
      },
      {
        Sid    = "AllowSendSSHPublicKey"
        Effect = "Allow"
        Action = [
          "ec2-instance-connect:SendSSHPublicKey"
        ]
        Resource = [
          "arn:aws:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:instance/*"
        ]
        Condition = {
          StringEquals = {
            "aws:ResourceTag/BraintrustDeploymentName" = var.deployment_name
          }
        }
      },
      {
        Sid    = "AllowInvokeFunctions"
        Effect = "Allow"
        Action = [
          "lambda:InvokeFunction",
          "lambda:InvokeFunctionUrl",
          "lambda:InvokeAsync",
          "lambda:GetFunction*"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "aws:ResourceTag/BraintrustDeploymentName" = var.deployment_name
          }
        }
      },
      {
        Sid    = "AllowReadSecrets"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = [
          var.database_secret_arn,
          var.redis_url_secret_arn,
        ]
      },
      {
        Sid    = "AllowKMSUse"
        Effect = "Allow"
        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey"
        ]
        Resource = [var.kms_key_arn]
      }
      ], var.database_credentials_kms_key_arn == null ? [] : [{
        Sid      = "AllowKMSDecryptDatabaseCredentialsKeyForSecretsManager"
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = var.database_credentials_kms_key_arn
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
          }
        }
    }])
  })
}

resource "aws_iam_role_policy" "braintrust_support_ec2_connect" {
  count = var.enable_braintrust_support_shell_access ? 1 : 0

  name = "ec2-instance-connect-bastion"
  role = aws_iam_role.braintrust_support[0].id

  policy = jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowDescribeInstancesAndEndpoints"
        Effect = "Allow"
        Action = [
          "ec2:DescribeInstances",
          "ec2:DescribeInstanceConnectEndpoints"
        ]
        Resource = "*"
      },
      {
        Sid    = "AllowEC2InstanceConnect"
        Effect = "Allow"
        Action = [
          "ec2-instance-connect:SendSSHPublicKey",
          "ec2-instance-connect:OpenTunnel"
        ]
        Resource = [
          "arn:aws:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:instance/${aws_instance.bastion[0].id}",
          "arn:aws:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:instance-connect-endpoint/${aws_ec2_instance_connect_endpoint.endpoint[0].id}"
        ]
      }
    ]
  })
}

data "aws_ami" "ubuntu" {
  most_recent = true

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-arm64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  owners = ["099720109477"] # Canonical
}

