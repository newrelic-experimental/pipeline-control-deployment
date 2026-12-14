# Azure Network Module
# Self-contained module for creating the VNet and networking infrastructure
# for the Pipeline Control Gateway on AKS. Azure equivalent of aws/1-vpc.
#
# Naming mirrors aws/1-vpc's cluster_name / vpc_name / shared_cluster_names
# pattern: cluster_name drives every resource name by default; vnet_name is
# an optional override for the shared-VNet case; node_subnet_names is the
# Azure equivalent of shared_cluster_names, falling back to [cluster_name].
#
# Two structural simplifications versus the AWS module (see README.md for detail):
#   - Azure subnets are regional, not zonal, so one subnet per cluster is enough --
#     no 3x per-AZ split like AWS. Zone spread for AKS nodes is a node-pool-level
#     setting in module 2-aks, not a subnet-level concern here.
#   - Azure's NAT Gateway attaches its own Public IP directly to itself and is
#     merely *associated* with a subnet -- it does not need a dedicated "home"
#     subnet the way AWS's NAT Gateway does, so there is no "public subnet" here.
#
# KNOWN LIMITATION: a single Azure NAT Gateway is zonal, and a subnet can only be
# associated with ONE NAT Gateway at a time -- so with one shared node subnet,
# outbound egress is NOT zone-redundant by default. See README.md.

locals {
  # name mirrors aws/1-vpc's local.vpc_name: defaults to cluster_name so
  # single-cluster users see no diff; override via vnet_name when shared.
  name = var.vnet_name != "" ? var.vnet_name : var.cluster_name

  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"

  # node_subnet_names mirrors aws/1-vpc's local.shared_cluster_names: the
  # list of clusters that need their own subnet, falling back to a single
  # entry for single-cluster use.
  node_subnet_names = length(var.node_subnet_names) > 0 ? var.node_subnet_names : [var.cluster_name]

  # Reserve the first /appgw_subnet_newbits block for the optional Application
  # Gateway subnet (index 0) regardless of whether it's actually created, so the
  # address plan stays stable if it's added later. Node subnets start at index 1.
  appgw_subnet_cidr = cidrsubnet(var.vnet_cidr, var.appgw_subnet_newbits, 0)

  node_subnet_cidrs = {
    for idx, subnet_name in local.node_subnet_names :
    subnet_name => cidrsubnet(var.vnet_cidr, var.appgw_subnet_newbits, idx + 1)
  }
}

resource "azurerm_resource_group" "main" {
  name     = local.resource_group_name
  location = var.location
  tags     = var.tags
}

resource "azurerm_virtual_network" "main" {
  name                = "${local.name}-vnet"
  address_space       = [var.vnet_cidr]
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags
}

# ─────────────────────────────────────────────────────────────────────────────
# Node subnets -- one per cluster named in local.node_subnet_names
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_subnet" "node" {
  for_each = local.node_subnet_cidrs

  name                 = "${local.name}-${each.key}-nodes"
  resource_group_name  = azurerm_resource_group.main.name
  virtual_network_name = azurerm_virtual_network.main.name
  address_prefixes     = [each.value]
}

# Single shared NSG across all node subnets. No custom rules are added:
# Azure's built-in default rules already deny all inbound from Internet and
# allow VirtualNetwork + AzureLoadBalancer inbound, which is the posture this
# design relies on (equivalent to AWS's "private subnet" behavior).
resource "azurerm_network_security_group" "node" {
  name                = "${local.name}-node-nsg"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags
}

resource "azurerm_subnet_network_security_group_association" "node" {
  for_each = azurerm_subnet.node

  subnet_id                 = each.value.id
  network_security_group_id = azurerm_network_security_group.node.id
}

# ─────────────────────────────────────────────────────────────────────────────
# Dedicated Application Gateway subnet -- only for the out-of-cluster topology
# (module 3-ingress/agic). Azure's platform enforces that nothing else may ever be deployed
# into this subnet.
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_subnet" "appgw" {
  count = var.create_appgw_subnet ? 1 : 0

  name                 = "${local.name}-appgw"
  resource_group_name  = azurerm_resource_group.main.name
  virtual_network_name = azurerm_virtual_network.main.name
  address_prefixes     = [local.appgw_subnet_cidr]
}

# Required by Azure for any NSG attached to an Application Gateway v2 subnet:
# the platform's own management/health-probe traffic needs this inbound
# allowance. It carries zero application traffic.
resource "azurerm_network_security_group" "appgw" {
  count = var.create_appgw_subnet ? 1 : 0

  name                = "${local.name}-appgw-nsg"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags

  security_rule {
    name                       = "AllowGatewayManager"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "65200-65535"
    source_address_prefix      = "GatewayManager"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "appgw" {
  count = var.create_appgw_subnet ? 1 : 0

  subnet_id                 = azurerm_subnet.appgw[0].id
  network_security_group_id = azurerm_network_security_group.appgw[0].id
}

# ─────────────────────────────────────────────────────────────────────────────
# NAT Gateway -- shared across every node subnet. See README.md for the
# zone-redundancy limitation of this approach.
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_public_ip" "nat" {
  count = var.enable_nat_gateway ? 1 : 0

  name                = "${local.name}-nat-pip"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = var.nat_gateway_zone != "" ? [var.nat_gateway_zone] : null
  tags                = var.tags
}

resource "azurerm_nat_gateway" "main" {
  count = var.enable_nat_gateway ? 1 : 0

  name                    = "${local.name}-nat"
  location                = azurerm_resource_group.main.location
  resource_group_name     = azurerm_resource_group.main.name
  sku_name                = "Standard"
  zones                   = var.nat_gateway_zone != "" ? [var.nat_gateway_zone] : null
  idle_timeout_in_minutes = 10
  tags                    = var.tags
}

resource "azurerm_nat_gateway_public_ip_association" "main" {
  count = var.enable_nat_gateway ? 1 : 0

  nat_gateway_id       = azurerm_nat_gateway.main[0].id
  public_ip_address_id = azurerm_public_ip.nat[0].id
}

# One NAT Gateway can be associated with multiple subnets -- this is what lets
# both the pcg-cluster and apps-cluster node subnets share one NAT Gateway. A
# subnet can only be associated with ONE NAT Gateway at a time, so this cannot
# be made zone-redundant by adding more NAT Gateways to the same subnet.
resource "azurerm_subnet_nat_gateway_association" "node" {
  for_each = var.enable_nat_gateway ? azurerm_subnet.node : {}

  subnet_id      = each.value.id
  nat_gateway_id = azurerm_nat_gateway.main[0].id
}
