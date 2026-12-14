# Azure AGIC Ingress Module Variables
#
# Naming mirrors azure/1-network and azure/2-aks: cluster_name drives naming
# and is also the BYO lookup key into earlier modules' resources.

variable "cluster_name" {
  description = "Name of the AKS cluster from module 2 (azure/2-aks) that AGIC will be installed into."
  type        = string
  default     = "pcg-cluster"
}

variable "vnet_name" {
  description = "Naming prefix used by module 1. Leave empty to default to cluster_name -- must match whatever module 1 actually used."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "Name of the Resource Group from module 1. Leave empty to default to '<name>-rg', matching module 1's own default."
  type        = string
  default     = ""
}

variable "location" {
  description = "Azure region. Must match modules 1 and 2."
  type        = string
  default     = "eastus"
}

variable "appgw_subnet_id" {
  description = "ID of the dedicated Application Gateway subnet from module 1 (only created there if create_appgw_subnet = true). Leave empty to look it up by name ('<name>-appgw')."
  type        = string
  default     = ""
}

variable "appgw_name" {
  description = "Name of the Application Gateway this module creates. Leave empty to default to '<name>-appgw'."
  type        = string
  default     = ""
}

variable "appgw_sku_tier" {
  description = "Application Gateway SKU tier. Standard_v2 is sufficient unless the WAF (Web Application Firewall) capability is needed, in which case use WAF_v2."
  type        = string
  default     = "Standard_v2"
}

variable "appgw_min_capacity" {
  description = "Minimum autoscale capacity (scale units) for the Application Gateway."
  type        = number
  default     = 1
}

variable "appgw_max_capacity" {
  description = "Maximum autoscale capacity (scale units) for the Application Gateway."
  type        = number
  default     = 2
}

variable "appgw_private_ip" {
  description = "Static private IP for the Application Gateway's real-traffic frontend. Must fall inside the Application Gateway subnet's CIDR (module 1's reserved block, default 10.0.0.0/24 -- so a .4 or higher address, since Azure reserves the first few addresses in every subnet)."
  type        = string
  default     = "10.0.0.10"
}

variable "agic_namespace" {
  description = "Namespace AGIC itself (the controller pod) is installed into. Separate from the namespace the actual Ingress objects it watches might live in -- AGIC watches all namespaces by default."
  type        = string
  default     = "kube-system"
}

variable "agic_chart_version" {
  description = "Chart version for the AGIC Helm chart (ingress-azure). Pinned to 1.9.13 (verified on MCR). Set to an empty string to fetch the latest."
  type        = string
  default     = "1.9.13"
}

variable "placeholder_listener_port" {
  description = "Port for the Application Gateway's bootstrap placeholder listener. Application Gateway cannot be created with zero listeners/rules at all, so this exists purely to satisfy that requirement until module 4 (DNS/TLS) exists and a real HTTPS listener + certificate can replace it. AGIC absorbs/overwrites this once real Ingress objects exist (module 5)."
  type        = number
  default     = 80
}

variable "tags" {
  description = "Additional tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}
