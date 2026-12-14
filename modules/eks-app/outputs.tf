output "api_url" {
  description = "HTTPS API URL to register with Braintrust."
  value       = local.api_url
  depends_on  = [helm_release.braintrust, aws_route53_record.api, aws_lb_listener_rule.gateway, aws_autoscaling_attachment.services, kubernetes_service_v1.ingress]
}
