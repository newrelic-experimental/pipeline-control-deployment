# Provider configuration for the private DNS zone module

terraform {
  required_version = ">= 1.3"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
  }

  # Remote state in YOUR existing Azure Storage account (secure default).
  # The storage account, container and resource group are not set here: they
  # come from azure/backend.hcl (copy azure/backend.hcl.example and fill it in;
  # scripts/deploy.sh can write it for you), passed as
  #   terraform init -backend-config=<path to azure/backend.hcl>
  # Sign-in is your Azure login (use_azuread_auth); no storage key is used.
  # Only the blob name (key) is fixed here: one state file per module.
  # To keep state in a local file instead, see "Terraform state" in azure/README.md.
  backend "azurerm" {
    key              = "pcg/azure/4.1-private-dns-zone.tfstate"
    use_azuread_auth = true
  }
}

provider "azurerm" {
  features {}
}
