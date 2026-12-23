output "key" {
  description = "Wrapping key configuration for Loop Runtime, or null if no key is provisioned."
  value       = var.create_key ? { arn = aws_kms_key.sandbox_ca[0].arn } : null
}
