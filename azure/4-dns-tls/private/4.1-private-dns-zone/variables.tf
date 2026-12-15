# Private DNS Zone Module Variables
# Mirrors aws/4-dns-tls/private/4.1-route53-private-zone.

variable "cluster_name" {
  description = "Name of the gateway (pcg) cluster. Used as the naming-prefix fallback when vnet_name is empty."
  type        = string
  default     = "pcg-cluster"
}

variable "vnet_name" {
  description = "Naming prefix used by module 1 for the shared VNet. Leave empty to default to cluster_name. The VNet is looked up as '<name>-vnet'."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "Resource Group from module 1 that holds the VNet. Leave empty to default to '<name>-rg'."
  type        = string
  default     = ""
}

variable "vnet_id" {
  description = "BYO: full resource ID of an existing VNet to link the zone to. When set, the '<name>-vnet' lookup (and vnet_name/resource_group_name for it) is skipped, so a VNet not created by module 1 -- or named differently -- works. Leave empty to look up module 1's VNet."
  type        = string
  default     = ""
}

variable "dns_resource_group_name" {
  description = "Resource Group the private DNS zone is created in. Leave empty to use resource_group_name. Set explicitly when vnet_id is used and you have no module 1 resource group."
  type        = string
  default     = ""
}

variable "additional_vnet_ids" {
  description = "Extra VNet IDs to link to the zone (mirrors AWS additional_vpc_ids). Only needed if the clusters live in different VNets; with the shared-VNet topology leave empty."
  type        = list(string)
  default     = []
}

variable "zone_name" {
  description = "Private DNS zone name. Azure requires at least two labels."
  type        = string
  default     = "internal.newrelic"
}

variable "tags" {
  description = "Tags applied to created resources."
  type        = map(string)
  default     = {}
}
