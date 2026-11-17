resource "aws_lambda_invocation" "rollout" {
  function_name = aws_lambda_function.waiter.function_name
  qualifier     = "$LATEST"
  input = jsonencode({
    deployment        = local.deployment
    wait_seconds      = aws_lambda_function.waiter.timeout - 60
    return_on_timeout = true
  })
  lifecycle {
    # API task definitions are create_before_destroy. A destroy-first replace
    # of these invocations in the same apply forms a dependency cycle, so match
    # them. Replacing an invocation only re-runs the waiter.
    create_before_destroy = true
    postcondition {
      condition     = contains(["complete", "timed_out"], try(jsondecode(self.result).status, ""))
      error_message = "Brainstore deployment returned an unexpected result; API deployment is blocked."
    }
  }
}

resource "aws_lambda_invocation" "retry" {
  function_name = aws_lambda_invocation.rollout.function_name
  qualifier     = aws_lambda_invocation.rollout.qualifier
  input = jsonencode({
    deployment   = local.deployment
    wait_seconds = aws_lambda_function.waiter.timeout - 60
  })
  lifecycle {
    # API task definitions are create_before_destroy. A destroy-first replace
    # of these invocations in the same apply forms a dependency cycle, so match
    # them. Replacing an invocation only re-runs the waiter.
    create_before_destroy = true
    replace_triggered_by  = [aws_lambda_invocation.rollout]
    postcondition {
      condition     = try(jsondecode(self.result).status == "complete", false)
      error_message = "Brainstore deployment did not complete; API deployment is blocked."
    }
  }
}

output "completion_id" {
  description = "Completion dependency for this exact Brainstore deployment."
  value       = aws_lambda_invocation.retry.id
}

output "waiter_log_group_arn" {
  description = "ARN of the waiter function's log group, for the waiter role's policy in modules/iam."
  value       = aws_cloudwatch_log_group.waiter.arn
}
