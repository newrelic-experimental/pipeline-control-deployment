# Azure AGIC Ingress Module Outputs

output "application_gateway_id" {
  description = "ID of the Application Gateway. Needed in module 5 if any additional wiring references it directly."
  value       = azurerm_application_gateway.main.id
}

output "application_gateway_name" {
  description = "Name of the Application Gateway."
  value       = azurerm_application_gateway.main.name
}

output "private_frontend_ip" {
  description = "The static private IP agents actually connect to. Consumed by module 4 to write the Private DNS A-record (can be written immediately -- this IP is static and known at creation time, unlike AWS's ALB hostname)."
  value       = var.appgw_private_ip
}

output "agic_identity_client_id" {
  description = "Client ID of AGIC's Workload Identity -- for reference/debugging."
  value       = azurerm_user_assigned_identity.agic.client_id
}

output "agic_service_account" {
  description = "Namespace/name of the ServiceAccount the AGIC chart creates for itself (deterministic due to fullnameOverride)."
  value       = "${var.agic_namespace}/ingress-azure"
}
