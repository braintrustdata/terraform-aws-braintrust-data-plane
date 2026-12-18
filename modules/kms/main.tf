resource "aws_kms_key" "braintrust" {
  description             = "KMS key for encrypting resources in the Braintrust data plane"
  key_usage               = "ENCRYPT_DECRYPT"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  policy = var.manage_key_policy ? jsonencode({ # nosemgrep
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid    = "AllowAccountIAMPermissions"
          Effect = "Allow"
          Principal = {
            AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
          }
          Action   = "kms:*"
          Resource = "*"
        },
        {
          Sid    = "AllowAutoScalingUseOfKey"
          Effect = "Allow"
          Principal = {
            AWS = [
              data.aws_iam_role.autoscaling_service_linked_role.arn
            ]
          }
          Action = [
            "kms:Encrypt",
            "kms:Decrypt",
            "kms:ReEncrypt*",
            "kms:GenerateDataKey*",
            "kms:DescribeKey",
          ],
          Resource = "*"
        },
        {
          Sid    = "AllowEC2UseOfKey"
          Effect = "Allow"
          Principal = {
            Service = "ec2.amazonaws.com"
          }
          Action = [
            "kms:Encrypt",
            "kms:Decrypt",
            "kms:ReEncrypt*",
            "kms:GenerateDataKey*",
          ],
          Resource = "*"
        },
        {
          Sid    = "AllowAttachmentOfPersistentResources"
          Effect = "Allow"
          Principal = {
            AWS = [
              data.aws_iam_role.autoscaling_service_linked_role.arn
            ]
          }
          Action = [
            "kms:CreateGrant"
          ],
          Resource = "*",
          Condition = {
            Bool = {
              "kms:GrantIsForAWSResource" : true
            }
          }
        },
        {
          Sid    = "AllowCloudWatchLogsUseOfKey"
          Effect = "Allow"
          Principal = {
            Service = "logs.${data.aws_region.current.region}.amazonaws.com"
          }
          Action = [
            "kms:Encrypt",
            "kms:Decrypt",
            "kms:ReEncrypt*",
            "kms:GenerateDataKey*",
            "kms:DescribeKey",
          ]
          Resource = "*"
          Condition = {
            ArnLike = {
              "kms:EncryptionContext:aws:logs:arn" : "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"
            }
          }
        },
        {
          Sid    = "AllowFlowLogsS3DeliveryUseOfKey"
          Effect = "Allow"
          Principal = {
            Service = "delivery.logs.amazonaws.com"
          }
          Action = [
            "kms:Encrypt",
            "kms:Decrypt",
            "kms:ReEncrypt*",
            "kms:GenerateDataKey*",
            "kms:DescribeKey",
          ]
          Resource = "*"
          Condition = {
            StringEquals = {
              "aws:SourceAccount" : data.aws_caller_identity.current.account_id
            }
            ArnLike = {
              "aws:SourceArn" : "arn:${data.aws_partition.current.partition}:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"
            }
          }
        },
        {
          Sid    = "AllowFargateGenerateDataKey"
          Effect = "Allow"
          Principal = {
            Service = "fargate.amazonaws.com"
          }
          Action = [
            "kms:GenerateDataKeyWithoutPlaintext",
          ]
          Resource = "*"
          Condition = {
            StringEquals = {
              "kms:EncryptionContext:aws:ecs:clusterAccount" : data.aws_caller_identity.current.account_id
              "kms:EncryptionContext:aws:ecs:clusterName" : var.deployment_name
            }
          }
        },
        {
          Sid    = "AllowFargateCreateGrant"
          Effect = "Allow"
          Principal = {
            Service = "fargate.amazonaws.com"
          }
          Action = [
            "kms:CreateGrant",
          ]
          Resource = "*"
          Condition = {
            StringEquals = {
              "kms:EncryptionContext:aws:ecs:clusterAccount" : data.aws_caller_identity.current.account_id
              "kms:EncryptionContext:aws:ecs:clusterName" : var.deployment_name
            }
            "ForAllValues:StringEquals" = {
              "kms:GrantOperations" : [
                "Decrypt",
              ]
            }
          }
        },
        {
          Sid    = "AllowFargateDescribeKey"
          Effect = "Allow"
          Principal = {
            Service = "fargate.amazonaws.com"
          }
          Action = [
            "kms:DescribeKey",
          ]
          Resource = "*"
        }
      ],
      var.additional_key_policies
    )
  }) : null

  tags = merge({
    Name                     = "${var.deployment_name}-main"
    BraintrustDeploymentName = var.deployment_name
  }, var.custom_tags)
}

locals {
  # Built once, because the freeze guard's deletion lookup finds the key by this name.
  kms_alias_name = "alias/braintrust/${var.deployment_name}"
}

resource "aws_kms_alias" "braintrust" {
  name          = local.kms_alias_name
  target_key_id = aws_kms_key.braintrust.key_id
}

locals {
  # The key and alias attributes the freeze guard protects. The arguments that
  # force key replacement are included so a configured replacement fails at
  # plan time; otherwise only the unknown new key_id would differ and the guard
  # would fail at apply, after the replacement.
  #
  # rotation_period_in_days is left out on purpose. The module doesn't set it,
  # so Terraform never plans a changed period back, and a stored value would
  # block every later plan after someone changes it outside Terraform.
  #
  # Adding a key here needs a release note. A frozen stack's stored output
  # predates the key, so the guard doesn't protect it until the operator runs
  # the off/on re-baseline.
  kms_key_freeze_protected = {
    policy                   = aws_kms_key.braintrust.policy
    description              = aws_kms_key.braintrust.description
    is_enabled               = aws_kms_key.braintrust.is_enabled
    enable_key_rotation      = aws_kms_key.braintrust.enable_key_rotation
    tags                     = aws_kms_key.braintrust.tags
    tags_all                 = aws_kms_key.braintrust.tags_all
    region                   = aws_kms_key.braintrust.region
    key_usage                = aws_kms_key.braintrust.key_usage
    customer_master_key_spec = aws_kms_key.braintrust.customer_master_key_spec
    multi_region             = aws_kms_key.braintrust.multi_region
    custom_key_store_id      = aws_kms_key.braintrust.custom_key_store_id
    xks_key_id               = aws_kms_key.braintrust.xks_key_id
    key_id                   = aws_kms_key.braintrust.key_id
    alias_name               = aws_kms_alias.braintrust.name
    alias_target_key_id      = aws_kms_alias.braintrust.target_key_id
  }

  # Ends every freeze guard error message.
  kms_key_freeze_recovery = "Restore the configuration, or for an agreed change set enable_kms_key_freeze = false, apply, then set it back to true against a plan with no key or alias changes. See MIGRATION_V8.md."
}

# Freeze guard. It stores the protected values when it's created and ignores
# later changes to its input, so self.output keeps the stored values. Each
# protected attribute has its own postcondition that compares the stored value
# with the planned one and fails the plan when the configuration changes it.
# One postcondition per attribute matters: a single comparison of the whole
# object returns unknown, not false, when a replacement leaves some attributes
# unknown, and Terraform defers an unknown condition to apply. Each stored value
# is read with try(), so a release that adds a protected attribute doesn't fail
# frozen stacks whose stored output predates it. The guard doesn't use
# prevent_destroy, so terraform destroy still works. It doesn't catch
# out-of-band drift, a -replace or taint on the key, or a caller key policy that
# is unknown at plan time; MIGRATION_V8.md lists those.
#
# Keep this list in step with kms_key_freeze_protected: one postcondition for
# each key.
resource "terraform_data" "kms_key_freeze" {
  count = var.enable_kms_key_freeze ? 1 : 0

  input = local.kms_key_freeze_protected

  lifecycle {
    ignore_changes = [input]

    postcondition {
      condition     = !var.manage_key_policy || try(self.output.policy, local.kms_key_freeze_protected.policy) == local.kms_key_freeze_protected.policy
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's policy. The value is not shown because it is long. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.description, local.kms_key_freeze_protected.description) == local.kms_key_freeze_protected.description
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's description from `${format("%v", try(self.output.description, local.kms_key_freeze_protected.description))}` to `${format("%v", local.kms_key_freeze_protected.description)}`. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.is_enabled, local.kms_key_freeze_protected.is_enabled) == local.kms_key_freeze_protected.is_enabled
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's enabled state from `${format("%v", try(self.output.is_enabled, local.kms_key_freeze_protected.is_enabled))}` to `${format("%v", local.kms_key_freeze_protected.is_enabled)}`. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.enable_key_rotation, local.kms_key_freeze_protected.enable_key_rotation) == local.kms_key_freeze_protected.enable_key_rotation
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's rotation setting from `${format("%v", try(self.output.enable_key_rotation, local.kms_key_freeze_protected.enable_key_rotation))}` to `${format("%v", local.kms_key_freeze_protected.enable_key_rotation)}`. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.tags, local.kms_key_freeze_protected.tags) == local.kms_key_freeze_protected.tags
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's tags. The value is not shown because it is long. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.tags_all, local.kms_key_freeze_protected.tags_all) == local.kms_key_freeze_protected.tags_all
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's tags_all. The value is not shown because it is long. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.region, local.kms_key_freeze_protected.region) == local.kms_key_freeze_protected.region
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's region from `${format("%v", try(self.output.region, local.kms_key_freeze_protected.region))}` to `${format("%v", local.kms_key_freeze_protected.region)}`. This change replaces the key. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.key_usage, local.kms_key_freeze_protected.key_usage) == local.kms_key_freeze_protected.key_usage
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's key_usage from `${format("%v", try(self.output.key_usage, local.kms_key_freeze_protected.key_usage))}` to `${format("%v", local.kms_key_freeze_protected.key_usage)}`. This change replaces the key. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.customer_master_key_spec, local.kms_key_freeze_protected.customer_master_key_spec) == local.kms_key_freeze_protected.customer_master_key_spec
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's customer_master_key_spec from `${format("%v", try(self.output.customer_master_key_spec, local.kms_key_freeze_protected.customer_master_key_spec))}` to `${format("%v", local.kms_key_freeze_protected.customer_master_key_spec)}`. This change replaces the key. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.multi_region, local.kms_key_freeze_protected.multi_region) == local.kms_key_freeze_protected.multi_region
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's multi_region from `${format("%v", try(self.output.multi_region, local.kms_key_freeze_protected.multi_region))}` to `${format("%v", local.kms_key_freeze_protected.multi_region)}`. This change replaces the key. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.custom_key_store_id, local.kms_key_freeze_protected.custom_key_store_id) == local.kms_key_freeze_protected.custom_key_store_id
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's custom_key_store_id from `${format("%v", try(self.output.custom_key_store_id, local.kms_key_freeze_protected.custom_key_store_id))}` to `${format("%v", local.kms_key_freeze_protected.custom_key_store_id)}`. This change replaces the key. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.xks_key_id, local.kms_key_freeze_protected.xks_key_id) == local.kms_key_freeze_protected.xks_key_id
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's xks_key_id from `${format("%v", try(self.output.xks_key_id, local.kms_key_freeze_protected.xks_key_id))}` to `${format("%v", local.kms_key_freeze_protected.xks_key_id)}`. This change replaces the key. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.key_id, local.kms_key_freeze_protected.key_id) == local.kms_key_freeze_protected.key_id
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS key's key_id from `${format("%v", try(self.output.key_id, local.kms_key_freeze_protected.key_id))}` to `${format("%v", local.kms_key_freeze_protected.key_id)}`. This change replaces the key. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.alias_name, local.kms_key_freeze_protected.alias_name) == local.kms_key_freeze_protected.alias_name
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS alias's alias name from `${format("%v", try(self.output.alias_name, local.kms_key_freeze_protected.alias_name))}` to `${format("%v", local.kms_key_freeze_protected.alias_name)}`. ${local.kms_key_freeze_recovery}"
    }

    postcondition {
      condition     = try(self.output.alias_target_key_id, local.kms_key_freeze_protected.alias_target_key_id) == local.kms_key_freeze_protected.alias_target_key_id
      error_message = "enable_kms_key_freeze is on and this plan changes the managed KMS alias's alias target from `${format("%v", try(self.output.alias_target_key_id, local.kms_key_freeze_protected.alias_target_key_id))}` to `${format("%v", local.kms_key_freeze_protected.alias_target_key_id)}`. ${local.kms_key_freeze_recovery}"
    }
  }
}

# Fails the plan when the frozen key is scheduled for deletion. It finds the key
# through the alias name built from the variable, with no reference from the key,
# the alias or the guard, so nothing upstream can defer this read to apply, and
# nothing reads it. A depends_on on the module call can still defer it.
# A key scheduled for deletion outside Terraform drops out of state on refresh,
# so without this lookup the plan creates a new key, and the checks that would
# catch it (key_id and alias_target_key_id) are unknown until apply.
#
# On a new stack the alias doesn't exist until the first apply, so this read
# fails the plan. Enable the guard in an apply after the one that creates the key.
#
# tflint reports it as unused. That's intended: only its postcondition matters,
# and a consumer would add a dependency edge that could defer the read.
# tflint-ignore: terraform_unused_declarations
data "aws_kms_key" "frozen_key_state" {
  count  = var.enable_kms_key_freeze ? 1 : 0
  key_id = local.kms_alias_name

  lifecycle {
    postcondition {
      condition     = self.key_state != "PendingDeletion"
      error_message = "enable_kms_key_freeze is on and the managed KMS key ${self.arn} is scheduled for deletion. A key in PendingDeletion is already unusable, so the data plane is likely degraded now, and the key can't be recovered once its 7-day deletion window ends. Run aws kms cancel-key-deletion --key-id ${self.arn} and aws kms enable-key --key-id ${self.arn}, then plan again. Don't apply a plan that creates a new key. See MIGRATION_V8.md."
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

# Account-owned prerequisite. Resolve it during planning so a fresh account
# fails before any resources are created, rather than at KMS CreateKey.
data "aws_iam_role" "autoscaling_service_linked_role" {
  name = "AWSServiceRoleForAutoScaling"

  lifecycle {
    postcondition {
      condition     = self.arn == "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling"
      error_message = "The AWS Auto Scaling service-linked role must exist before creating the data-plane KMS key. Run scripts/create-service-linked-roles.sh with credentials for the target AWS account, then rerun terraform plan."
    }
  }
}
