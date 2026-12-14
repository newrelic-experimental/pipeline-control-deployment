# Azure AKS Module Outputs

output "cluster_name" {
  description = "Name of the AKS cluster."
  value       = azurerm_kubernetes_cluster.main.name
}

output "cluster_id" {
  description = "ID of the AKS cluster."
  value       = azurerm_kubernetes_cluster.main.id
}

output "node_resource_group" {
  description = "The second, hidden resource group Azure auto-creates to hold the real VM scale sets/NICs/disks behind this cluster's nodes (named 'MC_<rg>_<cluster>_<region>'). Not managed directly by this module -- shown here so it isn't a surprise later."
  value       = azurerm_kubernetes_cluster.main.node_resource_group
}

output "oidc_issuer_url" {
  description = "OIDC issuer URL for this cluster -- consumed by module 3-ingress to set up Workload Identity (the Azure equivalent of AWS's IRSA)."
  value       = azurerm_kubernetes_cluster.main.oidc_issuer_url
}

output "cluster_identity_principal_id" {
  description = "Principal (object) ID of the cluster's user-assigned identity."
  value       = azurerm_user_assigned_identity.cluster.principal_id
}

output "kubelet_identity_client_id" {
  description = "Client ID of the kubelet identity -- needed if granting ACR pull access for a private registry later (skippable today; all charts pull from public registries, same as the AWS reference design)."
  value       = azurerm_user_assigned_identity.kubelet.client_id
}

output "node_subnet_id" {
  description = "ID of the subnet this cluster's nodes are actually placed into (either var.node_subnet_id, or the result of the by-name lookup)."
  value       = local.node_subnet_id
}

output "host" {
  description = "AKS API server endpoint. Sensitive because it's paired with the cluster CA cert for provider configuration."
  value       = azurerm_kubernetes_cluster.main.kube_config.0.host
  sensitive   = true
}

output "cluster_ca_certificate" {
  description = "Base64-encoded cluster CA certificate, for configuring the kubernetes/helm providers in later modules."
  value       = azurerm_kubernetes_cluster.main.kube_config.0.cluster_ca_certificate
  sensitive   = true
}

output "kube_config_raw" {
  description = "Raw kubeconfig for this cluster. Sensitive -- avoid printing this to logs or committing it anywhere."
  value       = azurerm_kubernetes_cluster.main.kube_config_raw
  sensitive   = true
}

output "configure_kubectl" {
  description = "Command to configure kubectl for this cluster."
  value       = "az aks get-credentials --resource-group ${local.resource_group_name} --name ${azurerm_kubernetes_cluster.main.name}"
}
