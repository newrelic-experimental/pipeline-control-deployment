# Root CA Backup (module 4.4)
#
# Creates an EMPTY Key Vault plus RBAC for the operators who back up and
# restore cert-manager's root CA. Terraform deliberately never touches the
# CA's private key: the key is copied cluster -> vault by scripts/backup-root-ca.sh
# and vault -> cluster by scripts/restore-root-ca.sh, so it never enters
# Terraform state.
#
# What Key Vault gives you here: durability (the root survives a cluster
# rebuild), access control (RBAC) and an audit trail. It does NOT make the key
# secret from a cluster admin -- once restored, the key is an ordinary
# Kubernetes Secret in the gateway cluster.

data "azurerm_client_config" "current" {}

locals {
  name                = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"
  # Key Vault names max out at 24 characters.
  vault_name = var.vault_name != "" ? var.vault_name : substr("${replace(local.name, "_", "-")}-ca-${var.vault_name_suffix}", 0, 24)

  operator_ids = toset(concat([data.azurerm_client_config.current.object_id], var.operator_object_ids))
}

data "azurerm_resource_group" "selected" {
  name = local.resource_group_name
}

resource "azurerm_key_vault" "root_ca" {
  name                = local.vault_name
  location            = data.azurerm_resource_group.selected.location
  resource_group_name = data.azurerm_resource_group.selected.name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard"

  enable_rbac_authorization  = true
  soft_delete_retention_days = var.soft_delete_retention_days
  purge_protection_enabled   = var.purge_protection_enabled

  tags = var.tags
}

resource "azurerm_role_assignment" "operators" {
  for_each = local.operator_ids

  scope                = azurerm_key_vault.root_ca.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = each.value
}
