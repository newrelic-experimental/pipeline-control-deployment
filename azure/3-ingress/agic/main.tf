# Azure AGIC Ingress Module (module 3)
# Builds the real Application Gateway, then installs AGIC (the controller
# that configures it based on Ingress objects created later in module 5).
# Azure equivalent of aws/3-ingress/alb -- but structurally reversed: AWS's
# controller creates AND configures the ALB from nothing; AGIC only
# configures a gateway Terraform must build first, with a placeholder
# listener, since Application Gateway cannot be created truly empty.
#
# Verified against the real ingress-azure chart (Azure/application-gateway-
# kubernetes-ingress, chart version 1.9.13) before writing this:
#   - armAuth.type = "workloadIdentity" + armAuth.identityClientID is a real,
#     documented option (not aadPodIdentity, which is legacy).
#   - The chart creates its OWN ServiceAccount automatically, with the
#     correct "azure.workload.identity/use: true" label AND the correct
#     "azure.workload.identity/client-id" annotation already wired from
#     armAuth.identityClientID -- no separate kubernetes_service_account
#     resource is needed on our side.
#   - The chart also applies that same label to the AGIC pod template
#     itself automatically when armAuth.type = "workloadIdentity" -- the
#     two-places-need-the-label Workload Identity requirement is handled
#     entirely by the chart, not something we have to configure manually.
#
# TLS: the listener below is an HTTP placeholder on var.placeholder_listener_port,
# because Application Gateway cannot be created with no listener. The real
# HTTP and HTTPS listeners are programmed by AGIC from the Ingress created in
# module 5, which names the TLS Secret (written by module 4.2) in spec.tls, so
# there is no ssl_certificate block here.

locals {
  name                = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"
  appgw_name          = var.appgw_name != "" ? var.appgw_name : "${local.name}-appgw"
  appgw_subnet_id     = var.appgw_subnet_id != "" ? var.appgw_subnet_id : data.azurerm_subnet.appgw[0].id
}

data "azurerm_client_config" "current" {}

data "azurerm_resource_group" "main" {
  name = local.resource_group_name
}

data "azurerm_kubernetes_cluster" "selected" {
  name                = var.cluster_name
  resource_group_name = local.resource_group_name
}

# BYO lookup path -- only runs if appgw_subnet_id wasn't passed directly.
data "azurerm_subnet" "appgw" {
  count = var.appgw_subnet_id == "" ? 1 : 0

  name                 = "${local.name}-appgw"
  virtual_network_name = "${local.name}-vnet"
  resource_group_name  = local.resource_group_name
}

# ─────────────────────────────────────────────────────────────────────────────
# The Application Gateway itself -- a real Terraform resource, unlike AWS's
# ALB, which the controller builds imperatively at runtime.
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_public_ip" "appgw" {
  name                = "${local.appgw_name}-pip"
  location            = var.location
  resource_group_name = local.resource_group_name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_application_gateway" "main" {
  name                = local.appgw_name
  location            = var.location
  resource_group_name = local.resource_group_name
  tags                = var.tags

  sku {
    name = var.appgw_sku_tier
    tier = var.appgw_sku_tier
  }

  autoscale_configuration {
    min_capacity = var.appgw_min_capacity
    max_capacity = var.appgw_max_capacity
  }

  # Explicit modern policy: Azure rejects the implicit default
  # (AppGwSslPolicy20150501, TLS 1.0/1.1) with
  # ApplicationGatewayDeprecatedTlsVersionUsedInSslPolicy. TLS 1.2 minimum.
  ssl_policy {
    policy_type = "Predefined"
    policy_name = "AppGwSslPolicy20220101"
  }

  gateway_ip_configuration {
    name      = "gateway-ip-config"
    subnet_id = local.appgw_subnet_id
  }

  # Mandatory public frontend IP -- Azure's v2 SKU platform requirement,
  # used ONLY for Azure's own management/health-probe traffic. No listener
  # below is ever bound to this one; real traffic never touches it.
  frontend_ip_configuration {
    name                 = "public-frontend"
    public_ip_address_id = azurerm_public_ip.appgw.id
  }

  # The real-traffic frontend -- static private IP, inside the dedicated
  # subnet, known at creation time (unlike AWS's ALB hostname, which is
  # only known after the fact).
  frontend_ip_configuration {
    name                          = "private-frontend"
    subnet_id                     = local.appgw_subnet_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.appgw_private_ip
  }

  frontend_port {
    name = "placeholder-port"
    port = var.placeholder_listener_port
  }

  # Placeholder backend pool/listener/settings/rule -- Application Gateway
  # cannot be created with none at all. AGIC absorbs/overwrites these once
  # it starts managing based on real Ingress objects (module 5). See the TLS
  # note at the top of this file.
  backend_address_pool {
    name = "placeholder-pool"
  }

  backend_http_settings {
    name                  = "placeholder-settings"
    port                  = 80
    protocol              = "Http"
    cookie_based_affinity = "Disabled"
  }

  http_listener {
    name                           = "placeholder-listener"
    frontend_ip_configuration_name = "private-frontend"
    frontend_port_name             = "placeholder-port"
    protocol                       = "Http"
  }

  request_routing_rule {
    name                       = "placeholder-rule"
    rule_type                  = "Basic"
    priority                   = 100
    http_listener_name         = "placeholder-listener"
    backend_address_pool_name  = "placeholder-pool"
    backend_http_settings_name = "placeholder-settings"
  }

  # AGIC owns everything below once it runs: it rewrites listeners, rules,
  # pools, settings, probes, ports and certificates from the cluster's Ingress
  # objects, and tags the gateway. The placeholders above exist only because
  # Azure will not create a gateway without them. Without this, any later
  # `terraform apply` of this module (for example after a role change) puts the
  # placeholders back and removes AGIC's listeners until AGIC is restarted.
  lifecycle {
    ignore_changes = [
      backend_address_pool,
      backend_http_settings,
      frontend_port,
      http_listener,
      probe,
      redirect_configuration,
      request_routing_rule,
      rewrite_rule_set,
      ssl_certificate,
      url_path_map,
      tags,
    ]
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# AGIC's identity -- Workload Identity, confirmed against the real chart
# (see the header comment). The chart creates its own ServiceAccount; we
# only need to know the deterministic name it will use, via fullnameOverride
# below, to build the federated credential's subject correctly.
# ─────────────────────────────────────────────────────────────────────────────

resource "azurerm_user_assigned_identity" "agic" {
  name                = "${var.cluster_name}-agic-identity"
  location            = var.location
  resource_group_name = local.resource_group_name
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "agic" {
  name                = "${var.cluster_name}-agic-federated-credential"
  resource_group_name = local.resource_group_name
  parent_id           = azurerm_user_assigned_identity.agic.id
  audience            = ["api://AzureADTokenExchange"]
  issuer              = data.azurerm_kubernetes_cluster.selected.oidc_issuer_url
  subject             = "system:serviceaccount:${var.agic_namespace}:ingress-azure"
}

# Least-privilege permissions for AGIC, as custom roles instead of Contributor
# on the gateway, Network Contributor on the subnet and Reader on the RG.
#
# Azure RBAC cannot be limited to "listeners and backend pools": those are
# properties of the Application Gateway, and AGIC edits them by re-writing the
# whole gateway, so write on the gateway itself is the narrowest grant that
# works. What the custom roles remove is everything else Contributor allows
# (deleting the gateway, touching any other resource type) plus Network
# Contributor's rights over the whole subnet and Reader's rights over the whole
# resource group.
#
# Each role is assigned at the narrowest scope that needs it:
#   - gateway:    read + write (the gateway is re-written on each reconcile) and
#                 backend health (AGIC reads it for probes and status)
#   - subnet:     join (Azure checks subnets/join/action on the gateway's subnet
#                 on every write; without it AGIC fails with
#                 ApplicationGatewayInsufficientPermissionOnSubnet)
#   - public IP:  read + join (AGIC reads the gateway's public frontend IP, and
#                 Azure checks publicIPAddresses/join/action on each write)
#   - RG:         read the resource group itself, to discover the gateway
#
# The action lists were assembled from Microsoft's AGIC documentation and the
# ARM checks above; verify them on a real deployment (see the README).

resource "azurerm_role_definition" "agic_appgw" {
  name        = "${var.cluster_name}-agic-appgw"
  scope       = azurerm_application_gateway.main.id
  description = "AGIC: edit one Application Gateway (listeners, backend pools, rules) and read its health."

  permissions {
    actions = [
      "Microsoft.Network/applicationGateways/read",
      "Microsoft.Network/applicationGateways/write",
      "Microsoft.Network/applicationGateways/backendhealth/action",
      "Microsoft.Network/applicationGateways/getBackendHealthOnDemand/action",
    ]
  }

  assignable_scopes = [azurerm_application_gateway.main.id]
}

resource "azurerm_role_assignment" "agic_appgw_contributor" {
  scope              = azurerm_application_gateway.main.id
  role_definition_id = azurerm_role_definition.agic_appgw.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.agic.principal_id
}

resource "azurerm_role_definition" "agic_subnet_join" {
  name        = "${var.cluster_name}-agic-subnet-join"
  scope       = local.appgw_subnet_id
  description = "AGIC: attach an Application Gateway to this subnet (no other subnet or network rights)."

  permissions {
    actions = [
      "Microsoft.Network/virtualNetworks/subnets/join/action",
    ]
  }

  assignable_scopes = [local.appgw_subnet_id]
}

resource "azurerm_role_assignment" "agic_subnet_join" {
  scope              = local.appgw_subnet_id
  role_definition_id = azurerm_role_definition.agic_subnet_join.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.agic.principal_id
}

resource "azurerm_role_definition" "agic_public_ip_join" {
  name        = "${var.cluster_name}-agic-publicip-join"
  scope       = azurerm_public_ip.appgw.id
  description = "AGIC: read and reference the gateway's public frontend IP when re-writing the gateway."

  permissions {
    actions = [
      "Microsoft.Network/publicIPAddresses/read",
      "Microsoft.Network/publicIPAddresses/join/action",
    ]
  }

  assignable_scopes = [azurerm_public_ip.appgw.id]
}

resource "azurerm_role_assignment" "agic_public_ip_join" {
  scope              = azurerm_public_ip.appgw.id
  role_definition_id = azurerm_role_definition.agic_public_ip_join.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.agic.principal_id
}

resource "azurerm_role_definition" "agic_rg_read" {
  name        = "${var.cluster_name}-agic-rg-read"
  scope       = data.azurerm_resource_group.main.id
  description = "AGIC: read the resource group itself (not its resources) to discover the gateway."

  permissions {
    actions = [
      "Microsoft.Resources/subscriptions/resourceGroups/read",
    ]
  }

  assignable_scopes = [data.azurerm_resource_group.main.id]
}

resource "azurerm_role_assignment" "agic_rg_reader" {
  scope              = data.azurerm_resource_group.main.id
  role_definition_id = azurerm_role_definition.agic_rg_read.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.agic.principal_id
}

# ─────────────────────────────────────────────────────────────────────────────
# AGIC itself.
#
# NOTE: the old Helm repo (appgwingress.blob.core.windows.net) now returns
# "409 Public access is not permitted"; the chart is published as an OCI
# artifact on MCR instead (verified: `helm show chart
# oci://mcr.microsoft.com/azure-application-gateway/charts/ingress-azure
# --version 1.9.13`).
# ─────────────────────────────────────────────────────────────────────────────

resource "helm_release" "agic" {
  name             = "ingress-azure"
  repository       = "oci://mcr.microsoft.com/azure-application-gateway/charts"
  chart            = "ingress-azure"
  namespace        = var.agic_namespace
  create_namespace = true
  version          = var.agic_chart_version != "" ? var.agic_chart_version : null

  # Deterministic ServiceAccount name -- must match the subject in the
  # federated credential above exactly.
  set {
    name  = "fullnameOverride"
    value = "ingress-azure"
  }

  set {
    name  = "appgw.subscriptionId"
    value = data.azurerm_client_config.current.subscription_id
  }

  set {
    name  = "appgw.resourceGroup"
    value = local.resource_group_name
  }

  set {
    name  = "appgw.name"
    value = azurerm_application_gateway.main.name
  }

  set {
    name  = "appgw.usePrivateIP"
    value = "true"
  }

  set {
    name  = "armAuth.type"
    value = "workloadIdentity"
  }

  set {
    name  = "armAuth.identityClientID"
    value = azurerm_user_assigned_identity.agic.client_id
  }

  set {
    name  = "rbac.enabled"
    value = "true"
  }

  timeout = 600
  wait    = true

  depends_on = [
    azurerm_role_assignment.agic_appgw_contributor,
    azurerm_role_assignment.agic_rg_reader,
    azurerm_role_assignment.agic_subnet_join,
    azurerm_federated_identity_credential.agic,
  ]
}
