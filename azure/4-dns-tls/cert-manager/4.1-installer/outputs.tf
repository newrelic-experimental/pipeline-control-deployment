# cert-manager Installer Module Outputs

output "namespace" {
  description = "Namespace cert-manager was installed into. Consumed by 4.2-cluster-issuer and 4.3-pcg-certificate."
  value       = var.create_namespace ? kubernetes_namespace_v1.cert_manager[0].metadata[0].name : var.namespace
}
