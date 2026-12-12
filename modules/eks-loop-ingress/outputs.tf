output "node_ports" {
  description = "Ports to set on the application NodePort services."
  value       = { for name, backend in local.backends : name => backend.node_port }
}

output "api_url" {
  description = "Private data plane API URL for Loop Runtime."
  value       = local.base_url
}

output "ai_proxy_url" {
  description = "Private AI Gateway proxy URL for Loop Runtime."
  value       = "${local.base_url}:${local.backends.gateway.listener_port}/v1/proxy"
}

output "brainstore_reader_url" {
  description = "Private Brainstore reader URL for Loop Runtime."
  value       = "${local.base_url}:${local.backends.brainstore.listener_port}"
}
