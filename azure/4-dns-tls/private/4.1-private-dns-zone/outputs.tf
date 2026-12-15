# Private DNS Zone Module Outputs

output "zone_id" {
  description = "ID of the private DNS zone."
  value       = azurerm_private_dns_zone.main.id
}

output "zone_name" {
  description = "Name of the private DNS zone. Consumed by module 5 (private_dns_zone_name)."
  value       = azurerm_private_dns_zone.main.name
}

output "dns_resource_group_name" {
  description = "Resource group holding the zone. Consumed by module 5 (private_dns_zone_resource_group_name)."
  value       = local.dns_resource_group_name
}

output "primary_vnet_id" {
  description = "ID of the VNet the zone is linked to."
  value       = local.vnet_id
}

output "example_pcg_hostname" {
  description = "Suggested gateway hostname inside the zone; use as pcg_hostname in modules 4.2 and 5."
  value       = "pcg.${azurerm_private_dns_zone.main.name}"
}
