# Out-of-Cluster TLS Module Outputs

output "ca_certificate_pem" {
  description = "PEM of the root CA. Distribute to any client that must trust the gateway."
  value       = local.ca_cert_pem
}

output "pcg_hostname" {
  description = "Hostname the server certificate was issued for. Use as pcg_hostname in module 5."
  value       = var.pcg_hostname
}

output "pcg_tls_secret_ref" {
  description = "Namespace/name of the server cert Secret in the pcg cluster. Use name as pcg_agic_tls_secret_name in module 5. With ca_source = \"cert-manager\" this module writes no server cert; use 4.3-pcg-certificate's secret_name instead."
  value       = local.terraform_ca ? "${var.pcg_namespace}/${kubernetes_secret_v1.pcg_tls[0].metadata[0].name}" : null
}

output "apps_ca_bundle_secret_ref" {
  description = "Namespace/name of the CA-bundle Secret in the apps cluster. Mount it in app pods to trust the gateway."
  value       = "${var.apps_namespace}/${kubernetes_secret_v1.apps_ca_bundle.metadata[0].name}"
}
