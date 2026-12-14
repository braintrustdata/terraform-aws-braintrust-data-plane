# Lets the ECS API create, resize, route and destroy pools. Scoped to the pools
# cluster, the bstr-* target groups and the pool listeners where AWS supports
# resource-level permissions.
resource "aws_iam_role_policy" "api_pool_management" {
  name = "${var.deployment_name}-brainstore-pool-management"
  role = var.api_role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ManagePoolServices"
        Effect = "Allow"
        Action = [
          "ecs:CreateService",
          "ecs:DeleteService",
          "ecs:DescribeServices",
          "ecs:TagResource",
          "ecs:UpdateService",
        ]
        Resource = local.pool_service_arn_pattern
      },
      {
        Sid      = "DescribeSharedReaderService"
        Effect   = "Allow"
        Action   = "ecs:DescribeServices"
        Resource = local.shared_reader_service_arn
      },
      {
        # RegisterTaskDefinition and DescribeTaskDefinition don't support
        # resource-level permissions.
        Sid      = "RegisterPoolTaskDefinitions"
        Effect   = "Allow"
        Action   = ["ecs:RegisterTaskDefinition", "ecs:DescribeTaskDefinition"]
        Resource = "*"
      },
      {
        Sid      = "TagPoolTaskDefinitions"
        Effect   = "Allow"
        Action   = "ecs:TagResource"
        Resource = local.pool_task_definition_pattern
      },
      {
        Sid      = "PassReaderRoles"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = [aws_iam_role.task_execution.arn, var.brainstore_iam_role_arn]
        Condition = {
          StringEquals = { "iam:PassedToService" = "ecs-tasks.amazonaws.com" }
        }
      },
      {
        Sid    = "DescribePoolLoadBalancerResources"
        Effect = "Allow"
        Action = [
          "elasticloadbalancing:DescribeListeners",
          "elasticloadbalancing:DescribeLoadBalancers",
          "elasticloadbalancing:DescribeRules",
          "elasticloadbalancing:DescribeTargetGroups",
        ]
        Resource = "*"
      },
      {
        Sid    = "ManagePoolTargetGroups"
        Effect = "Allow"
        Action = [
          "elasticloadbalancing:AddTags",
          "elasticloadbalancing:CreateTargetGroup",
          "elasticloadbalancing:DeleteTargetGroup",
          "elasticloadbalancing:ModifyTargetGroupAttributes",
        ]
        Resource = local.pool_target_group_arn_pattern
      },
      {
        Sid      = "CreatePoolListenerRules"
        Effect   = "Allow"
        Action   = "elasticloadbalancing:CreateRule"
        Resource = [for listener in aws_lb_listener.pools : listener.arn]
      },
      {
        Sid      = "ManagePoolListenerRules"
        Effect   = "Allow"
        Action   = ["elasticloadbalancing:ModifyRule", "elasticloadbalancing:DeleteRule"]
        Resource = local.pool_listener_rule_arns
      },
    ]
  })
}
