# Root CA Backup Module Outputs

output "vault_name" {
  description = "Key Vault name. Pass to scripts/backup-root-ca.sh and scripts/restore-root-ca.sh."
  value       = azurerm_key_vault.root_ca.name
}

output "backup_secret_name" {
  description = "Key Vault secret the scripts store the root CA under."
  value       = var.backup_secret_name
}

output "backup_command" {
  description = "Run after 4.2-cluster-issuer has issued the root CA."
  value       = "${path.module}/scripts/backup-root-ca.sh --cluster ${var.cluster_name} --resource-group ${local.resource_group_name} --vault ${azurerm_key_vault.root_ca.name} --secret-name ${var.backup_secret_name}"
}

output "restore_command" {
  description = "Run on a rebuilt cluster BEFORE applying 4.2-cluster-issuer with create_root_certificate = false."
  value       = "${path.module}/scripts/restore-root-ca.sh --cluster ${var.cluster_name} --resource-group ${local.resource_group_name} --vault ${azurerm_key_vault.root_ca.name} --secret-name ${var.backup_secret_name}"
}
