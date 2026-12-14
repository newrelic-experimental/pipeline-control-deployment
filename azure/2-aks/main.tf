# Azure AKS Module
# Self-contained module for creating an AKS cluster inside module 1's network.
# Azure equivalent of aws/2-eks.
#
# Naming/BYO pattern mirrors aws/2-eks exactly: cluster_name drives naming,
# and -- unless node_subnet_id is passed directly -- this module looks up
# module 1's subnet by the same name convention module 1 used, the same way
# aws/2-eks looks up 1-vpc's VPC/subnets by tag.
#
# Two real Azure-specific requirements with no AWS parallel, handled below:
#   - A user-assigned identity for the cluster is created and granted
#     "Network Contributor" on the node subnet BEFORE the cluster exists --
#     this avoids the chicken-and-egg problem where a system-assigned
#     identity doesn't exist yet at the moment AKS needs subnet permissions.
#   - AKS requires an explicit kubelet identity when the cluster identity is
#     user-assigned (it can't auto-provision one itself in that case), so a
#     second identity + a "Managed Identity Operator" role assignment is
#     created for that purpose.

locals {
  name                = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"
  node_subnet_id      = var.node_subnet_id != "" ? var.node_subnet_id : data.azurerm_subnet.node[0].id

  # Nodes reach the API server from the public IP(s) of module 1's NAT gateway
  # (it is attached to the node subnets and overrides the load balancer's
  # outbound address). AKS only auto-authorizes its load balancer's IP, so with
  # an IP-restricted API server the nodes would time out and the cluster would
  # fail with VMExtensionError_K8SAPIServerConnFail. Authorize those IPs too.
  authorize_nat_egress = (
    var.authorize_nat_gateway_egress
    && var.node_subnet_id == ""
    && !var.private_cluster_enabled
    && length(var.api_server_authorized_ip_ranges) > 0
  )
  nat_egress_cidrs = [for ip in data.azurerm_public_ip.nat_egress : "${ip.ip_address}/32"]

  api_server_authorized_ip_ranges = distinct(concat(var.api_server_authorized_ip_ranges, local.nat_egress_cidrs))
}

# Module 1's NAT gateway and its public IP(s). Only looked up for the
# module-1 network (node_subnet_id not passed); see authorize_nat_gateway_egress.
data "azurerm_nat_gateway" "egress" {
  count = local.authorize_nat_egress ? 1 : 0

  name                = "${local.name}-nat"
  resource_group_name = local.resource_group_name
}

data "azurerm_public_ip" "nat_egress" {
  for_each = local.authorize_nat_egress ? toset(data.azurerm_nat_gateway.egress[0].public_ip_address_ids) : toset([])

  name                = element(split("/", each.value), length(split("/", each.value)) - 1)
  resource_group_name = split("/", each.value)[4]
}

# BYO lookup path -- only runs if node_subnet_id wasn't passed directly.
# Mirrors aws/2-eks's data "aws_subnets" "private" tag lookup, just by name
# instead of tag, since Azure doesn't need tag-based discovery the way AWS's
# ALB/EKS tooling does.
data "azurerm_subnet" "node" {
  count = var.node_subnet_id == "" ? 1 : 0

  name                 = "${local.name}-${var.cluster_name}-nodes"
  virtual_network_name = "${local.name}-vnet"
  resource_group_name  = local.resource_group_name
}

# ─────────────────────────────────────────────────────────────────────────────
# Identities -- created before the cluster so subnet permissions exist by
# the time AKS needs them.
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_user_assigned_identity" "cluster" {
  name                = "${var.cluster_name}-identity"
  location            = var.location
  resource_group_name = local.resource_group_name
  tags                = var.tags
}

resource "azurerm_role_assignment" "cluster_network" {
  scope                = local.node_subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
}

resource "azurerm_user_assigned_identity" "kubelet" {
  name                = "${var.cluster_name}-kubelet-identity"
  location            = var.location
  resource_group_name = local.resource_group_name
  tags                = var.tags
}

# Lets the cluster identity actually hand out the kubelet identity to nodes.
resource "azurerm_role_assignment" "cluster_kubelet_operator" {
  scope                = azurerm_user_assigned_identity.kubelet.id
  role_definition_name = "Managed Identity Operator"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
}

# ─────────────────────────────────────────────────────────────────────────────
# AKS cluster
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_kubernetes_cluster" "main" {
  name                = var.cluster_name
  location            = var.location
  resource_group_name = local.resource_group_name
  dns_prefix          = var.cluster_name
  kubernetes_version  = var.kubernetes_version != "" ? var.kubernetes_version : null

  # Enables Workload Identity -- the Azure equivalent of AWS's IRSA, used by
  # module 3's ingress controller (for example AGIC) to get real Azure
  # permissions without embedding credentials in a pod.
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  private_cluster_enabled = var.private_cluster_enabled

  # AKS's internal Service network (ClusterIP resolution only, never routed
  # on the real VNet) still must not overlap the VNet's actual address space
  # -- Azure rejects cluster creation outright if it does, rather than
  # silently working around it. Must be disjoint from var.vnet_cidr in
  # module 1 (default 10.0.0.0/16), hence a totally different private range
  # here by default.
  network_profile {
    network_plugin = "azure"
    service_cidr   = var.service_cidr
    dns_service_ip = var.dns_service_ip
  }

  dynamic "api_server_access_profile" {
    for_each = length(local.api_server_authorized_ip_ranges) > 0 ? [1] : []
    content {
      authorized_ip_ranges = local.api_server_authorized_ip_ranges
    }
  }

  default_node_pool {
    name                = "default"
    vm_size             = var.node_pool.vm_size
    vnet_subnet_id      = local.node_subnet_id
    zones               = var.availability_zones
    os_disk_size_gb     = var.node_pool.os_disk_size_gb
    enable_auto_scaling = var.node_pool.enable_auto_scaling
    node_count          = var.node_pool.enable_auto_scaling ? null : var.node_pool.node_count
    min_count           = var.node_pool.enable_auto_scaling ? var.node_pool.min_count : null
    max_count           = var.node_pool.enable_auto_scaling ? var.node_pool.max_count : null
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.cluster.id]
  }

  kubelet_identity {
    client_id                 = azurerm_user_assigned_identity.kubelet.client_id
    object_id                 = azurerm_user_assigned_identity.kubelet.principal_id
    user_assigned_identity_id = azurerm_user_assigned_identity.kubelet.id
  }

  tags = var.tags

  lifecycle {
    precondition {
      condition     = var.private_cluster_enabled || length(var.api_server_authorized_ip_ranges) > 0 || var.allow_unrestricted_api_server
      error_message = "The AKS API server must be restricted. Set private_cluster_enabled = true, or set api_server_authorized_ip_ranges to your admin CIDR(s) (for example [\"203.0.113.10/32\"]). To deliberately leave it open to the internet, set allow_unrestricted_api_server = true."
    }
  }

  depends_on = [
    azurerm_role_assignment.cluster_network,
    azurerm_role_assignment.cluster_kubelet_operator,
  ]
}

# ─────────────────────────────────────────────────────────────────────────────
# Extra node pools, if any -- mirrors aws/2-eks's for_each over node_groups
# beyond the first entry.
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_kubernetes_cluster_node_pool" "extra" {
  for_each = var.extra_node_pools

  name                  = each.key
  kubernetes_cluster_id = azurerm_kubernetes_cluster.main.id
  vm_size               = each.value.vm_size
  vnet_subnet_id        = local.node_subnet_id
  zones                 = var.availability_zones
  os_disk_size_gb       = each.value.os_disk_size_gb
  enable_auto_scaling   = each.value.enable_auto_scaling
  node_count            = each.value.enable_auto_scaling ? null : each.value.node_count
  min_count             = each.value.enable_auto_scaling ? each.value.min_count : null
  max_count             = each.value.enable_auto_scaling ? each.value.max_count : null
  tags                  = var.tags
}
