# Azure Private DNS Zone Module
# Azure equivalent of aws/4-dns-tls/private/4.1-route53-private-zone.
#
# Creates a private DNS zone and links it to the shared VNet so that both the
# gateway (pcg) cluster and the apps cluster resolve the gateway hostname to
# the Application Gateway's private IP (A-record is written in module 5).
#
# Azure difference: Route53 embeds the VPC association inside the zone
# resource; Azure splits it into a zone plus separate virtual network links.

locals {
  name                    = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name     = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"
  dns_resource_group_name = var.dns_resource_group_name != "" ? var.dns_resource_group_name : local.resource_group_name
  vnet_id                 = var.vnet_id != "" ? var.vnet_id : data.azurerm_virtual_network.primary[0].id
}

# Lookup of module 1's VNet by name convention (mirrors aws's VPC lookup by
# Name tag). Skipped when vnet_id is passed directly (BYO VNet).
data "azurerm_virtual_network" "primary" {
  count = var.vnet_id == "" ? 1 : 0

  name                = "${local.name}-vnet"
  resource_group_name = local.resource_group_name
}

resource "azurerm_private_dns_zone" "main" {
  name                = var.zone_name
  resource_group_name = local.dns_resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "primary" {
  name                  = "${local.name}-link"
  resource_group_name   = local.dns_resource_group_name
  private_dns_zone_name = azurerm_private_dns_zone.main.name
  virtual_network_id    = local.vnet_id
  registration_enabled  = false
  tags                  = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "additional" {
  for_each = { for idx, id in var.additional_vnet_ids : tostring(idx) => id }

  name                  = "${local.name}-link-extra-${each.key}"
  resource_group_name   = local.dns_resource_group_name
  private_dns_zone_name = azurerm_private_dns_zone.main.name
  virtual_network_id    = each.value
  registration_enabled  = false
  tags                  = var.tags
}
