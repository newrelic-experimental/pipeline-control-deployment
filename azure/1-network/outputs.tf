# Azure Network Module Outputs

output "cluster_name" {
  description = "Cluster name for reference (var.cluster_name, unchanged)."
  value       = var.cluster_name
}

output "name" {
  description = "The naming prefix actually used for every resource in this module (vnet_name if set, otherwise cluster_name). Downstream modules use this to derive matching names, the same way aws/1-vpc's vpc_name output works."
  value       = local.name
}

output "node_subnet_names" {
  description = "List of cluster names that got their own node subnet (either var.node_subnet_names, or [cluster_name] if that was left empty)."
  value       = local.node_subnet_names
}

output "resource_group_name" {
  description = "Name of the resource group. Consumed by every later module."
  value       = azurerm_resource_group.main.name
}

output "location" {
  description = "Azure region. Consumed by every later module."
  value       = azurerm_resource_group.main.location
}

output "vnet_id" {
  description = "ID of the Virtual Network."
  value       = azurerm_virtual_network.main.id
}

output "vnet_name" {
  description = "Full name of the Virtual Network resource (i.e. '<name>-vnet')."
  value       = azurerm_virtual_network.main.name
}

output "node_subnet_ids" {
  description = "Map of cluster name -> node subnet ID. Consumed by module 2-aks to place each cluster's nodes."
  value       = { for subnet_name, subnet in azurerm_subnet.node : subnet_name => subnet.id }
}

output "appgw_subnet_id" {
  description = "ID of the dedicated Application Gateway subnet, or null if create_appgw_subnet is false. Consumed by 3-ingress/agic (out-of-cluster topology only)."
  value       = var.create_appgw_subnet ? azurerm_subnet.appgw[0].id : null
}

output "nat_gateway_id" {
  description = "ID of the shared NAT Gateway, or null if enable_nat_gateway is false."
  value       = var.enable_nat_gateway ? azurerm_nat_gateway.main[0].id : null
}
