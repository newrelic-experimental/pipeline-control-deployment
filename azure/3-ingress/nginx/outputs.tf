# Azure Intra-cluster NGINX Module Outputs

output "service_name" {
  description = "Name of the NGINX service."
  value       = kubernetes_service_v1.nginx.metadata[0].name
}

output "service_namespace" {
  description = "Namespace of the NGINX service."
  value       = kubernetes_service_v1.nginx.metadata[0].namespace
}

output "cluster_ip" {
  description = "ClusterIP of the NGINX service."
  value       = kubernetes_service_v1.nginx.spec[0].cluster_ip
}

output "http_endpoint" {
  description = "HTTP endpoint for NGINX."
  value       = "${kubernetes_service_v1.nginx.metadata[0].name}.${var.namespace}.svc.cluster.local:80"
}

output "https_endpoint" {
  description = "HTTPS endpoint for NGINX (only meaningful once nginx_tls_enabled = true)."
  value       = "${kubernetes_service_v1.nginx.metadata[0].name}.${var.namespace}.svc.cluster.local:443"
}

output "grpc_endpoint" {
  description = "gRPC endpoint for NGINX."
  value       = "${kubernetes_service_v1.nginx.metadata[0].name}.${var.namespace}.svc.cluster.local:4317"
}

output "pcg_hostname" {
  description = "Kubernetes-native Service DNS name apps use to reach the gateway (via NGINX)."
  value       = var.pcg_hostname
}

output "agent_config_example" {
  description = "Example agent configuration for apps in this cluster."
  value       = <<-EOT
    # Add to your app deployment:
    env:
      - name: NEW_RELIC_HOST
        value: "${var.pcg_hostname}"
      - name: NEW_RELIC_PORT
        value: "80"
    # If using OTLP exporter:
      - name: OTEL_EXPORTER_OTLP_ENDPOINT
        value: "http://${var.pcg_hostname}:80"   # or "${var.pcg_hostname}:4317" for gRPC
    # NOTE: this example is plain HTTP on port 80, which NGINX serves in both modes.
    # With nginx_tls_enabled = true (the default), prefer https:// on port 443 and
    # mount the pcg-ca-bundle Secret as the trust source.
  EOT
}
