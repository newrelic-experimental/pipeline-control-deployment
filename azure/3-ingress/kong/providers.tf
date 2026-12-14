# Provider configuration for the Azure Kong ingress module

terraform {
  required_version = ">= 1.3"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36" # same pin as the other Azure modules
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.0"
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
    key              = "pcg/azure/3-ingress-kong.tfstate"
    use_azuread_auth = true
  }
}

provider "azurerm" {
  features {}
}

# Configured by looking up module 2's cluster directly -- same pattern as the
# nginx and agic modules.
provider "kubernetes" {
  host                   = data.azurerm_kubernetes_cluster.selected.kube_config.0.host
  client_certificate     = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.client_certificate)
  client_key             = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.client_key)
  cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.cluster_ca_certificate)
}

provider "helm" {
  kubernetes {
    host                   = data.azurerm_kubernetes_cluster.selected.kube_config.0.host
    client_certificate     = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.client_certificate)
    client_key             = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.client_key)
    cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.cluster_ca_certificate)
  }
}
