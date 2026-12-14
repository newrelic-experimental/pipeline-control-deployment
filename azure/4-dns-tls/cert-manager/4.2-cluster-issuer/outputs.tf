# Cluster Issuer Module Outputs

output "issuer_name" {
  description = "Name of the real, reusable ClusterIssuer. Consumed by 4.3-pcg-certificate."
  value       = var.issuer_name
}

output "ca_secret_name" {
  description = "Name of the Secret holding the internal CA's certificate + private key. Consumed by 4.3-pcg-certificate to export the CA public cert for apps to trust."
  value       = var.ca_secret_name
}

output "ca_secret_namespace" {
  description = "Namespace the CA secret lives in."
  value       = var.namespace
}

output "ca_public_configmap_name" {
  description = "Name of the ConfigMap (key ca.crt, public certificate only) that trust-manager publishes in `namespace`, or null when publish_ca_public_bundle = false. Read by 4.3-pcg-certificate and private/4.2-out-of-cluster-tls."
  value       = var.publish_ca_public_bundle ? var.ca_public_configmap_name : null
}
