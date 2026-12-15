# Root CA Backup Module Variables

variable "cluster_name" {
  description = "Name of the gateway (pcg) AKS cluster. Used to default the vault name and resource group."
  type        = string
  default     = "pcg-cluster"
}

variable "vnet_name" {
  description = "Naming prefix used by module 1. Leave empty to default to cluster_name."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "Resource Group to create the vault in. Leave empty to default to '<name>-rg' (module 1's shared RG)."
  type        = string
  default     = ""
}

variable "vault_name" {
  description = "Globally unique Key Vault name (3-24 chars, letters/digits/hyphens). Leave empty to derive '<name>-ca-<suffix>'."
  type        = string
  default     = ""
}

variable "vault_name_suffix" {
  description = "Short suffix appended to the derived vault name. Change it if a destroyed vault's name is still reserved by soft-delete."
  type        = string
  default     = "01"
}

variable "soft_delete_retention_days" {
  description = "Days a deleted vault/secret is recoverable (7-90)."
  type        = number
  default     = 90
}

variable "purge_protection_enabled" {
  description = "Block permanent deletion during the retention window. Recommended: the vault holds the only copy that survives a cluster rebuild."
  type        = bool
  default     = true
}

variable "backup_secret_name" {
  description = "Name of the Key Vault secret the backup script writes the root CA (cert + key PEM) to."
  type        = string
  default     = "pcg-root-ca"
}

variable "operator_object_ids" {
  description = "Object IDs of users/groups/service principals allowed to run the backup and restore scripts (granted Key Vault Secrets Officer). The identity running Terraform is always included."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to the vault."
  type        = map(string)
  default     = {}
}
