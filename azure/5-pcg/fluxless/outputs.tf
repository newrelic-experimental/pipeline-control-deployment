# Fluxless Gateway Install Module Outputs

output "pcg_namespace" {
  description = "Namespace the gateway was deployed into."
  value       = var.pcg_namespace
}

output "pcg_release_name" {
  description = "Helm release name for the gateway chart."
  value       = helm_release.pcg.name
}

output "agent_control_release_name" {
  description = "Helm release name for agent-control-deployment."
  value       = helm_release.agent_control.name
}

output "gateway_service_dns" {
  description = "In-cluster Service DNS name for the gateway -- what azure/3-ingress/nginx's upstream directives resolve."
  value       = "${var.pcg_service_name}.${var.pcg_namespace}.svc.cluster.local"
}

output "grpc_endpoint" {
  description = "host:port senders use for OTLP gRPC (plaintext), or null when create_grpc_internal_lb is false."
  value       = var.create_grpc_internal_lb ? "${var.grpc_hostname}:4317" : null
}

output "grpc_internal_lb_ip" {
  description = "Private IP of the gRPC internal load balancer, or null when disabled."
  value       = var.create_grpc_internal_lb ? kubernetes_service_v1.pcg_grpc_internal[0].status[0].load_balancer[0].ingress[0].ip : null
}
