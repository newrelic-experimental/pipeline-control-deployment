# Azure Network Module Variables

variable "cluster_name" {
  description = "Name of the AKS cluster (used for naming). For single-cluster setups, this also drives every resource name this module creates and the default entry in node_subnet_names. For multi-cluster (2 clusters sharing 1 VNet), set vnet_name explicitly and list both cluster names in node_subnet_names instead."
  type        = string
  default     = "pcg-cluster"
}

variable "vnet_name" {
  description = "Name prefix used for the VNet and every resource this module creates (subnets, NSGs, NAT Gateway, resource group). Leave empty to default to cluster_name. Set explicitly (e.g. 'pcg-shared') when this VNet hosts more than one AKS cluster."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "Name of the Resource Group this module creates. Contains every resource this module creates. Leave empty to default to '<name>-rg', where <name> is vnet_name (or cluster_name if vnet_name is unset)."
  type        = string
  default     = ""
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "eastus"
}

variable "vnet_cidr" {
  description = "CIDR block for the VNet."
  type        = string
  default     = "10.0.0.0/16"
}

variable "node_subnet_names" {
  description = "Names of the clusters that each need their own node subnet. One subnet is enough per cluster -- Azure subnets span every availability zone in the region, unlike AWS, where each subnet lives in exactly one AZ. Leave empty to default to [cluster_name] for single-cluster use. For the out-of-cluster topology, set explicitly to both cluster names, e.g. [\"pcg-cluster\", \"apps-cluster\"]."
  type        = list(string)
  default     = []
}

variable "create_appgw_subnet" {
  description = "Whether to reserve a dedicated, exclusive subnet for Application Gateway (used by 3-ingress/agic, the out-of-cluster topology only). Azure's platform forbids deploying anything else into this subnet once created, so it must be reserved up front, before AKS nodes are provisioned. Leave false for the intra-cluster topology -- NGINX and Kong need no dedicated subnet."
  type        = bool
  default     = false
}

variable "appgw_subnet_newbits" {
  description = "Size of the reserved Application Gateway subnet, expressed as additional bits on top of var.vnet_cidr (passed to cidrsubnet). Default 8 on a /16 VNet yields a /24 (256 addresses), the size Microsoft recommends for autoscale headroom. The address block is reserved at index 0 regardless of create_appgw_subnet, so the address plan stays stable if the subnet is added later."
  type        = number
  default     = 8
}

variable "enable_nat_gateway" {
  description = "Whether to create a shared NAT Gateway for outbound-only internet access from the node subnet(s). One NAT Gateway is associated with every node subnet this module creates -- a single NAT Gateway can be associated with multiple subnets in the same VNet."
  type        = bool
  default     = true
}

variable "nat_gateway_zone" {
  description = "Availability zone to pin the NAT Gateway (and its Public IP) to, e.g. \"1\". Leave empty for Azure's default (no explicit zone) placement. NOTE: a single Azure NAT Gateway is inherently zonal, and a subnet can only be associated with ONE NAT Gateway at a time -- pinning a zone here does NOT make outbound egress zone-redundant. See README.md for the zone-redundant alternative (a Standard Load Balancer with outbound rules) if that's a hard requirement."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Additional tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}
