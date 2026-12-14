# Gateway Certificate Module Outputs

output "secret_name" {
  description = "Name of the Secret the gateway's certificate + key are written to. Consumed by azure/3-ingress/nginx's tls_secret_name (once nginx_tls_enabled = true) and by azure/3-ingress/agic's future real-cert work."
  value       = var.secret_name
}

output "pcg_namespace" {
  description = "Namespace the gateway certificate (and CA bundle) live in."
  value       = var.create_namespace ? kubernetes_namespace_v1.pcg[0].metadata[0].name : var.pcg_namespace
}

output "ca_bundle_secret_name" {
  description = "Name of the exported CA bundle Secret ('pcg-ca-bundle'), or null if ca_secret_name was left empty. Apps mount this as their CA trust source."
  value       = var.ca_secret_name != "" ? kubernetes_secret_v1.ca_bundle[0].metadata[0].name : null
}

output "dns_names" {
  description = "Full list of SANs on the gateway certificate -- useful for confirming a given hostname is actually covered."
  value       = local.dns_names
}
