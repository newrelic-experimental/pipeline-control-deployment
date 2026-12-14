# Provider configuration for the out-of-cluster TLS module
#
# Two aliased kubernetes providers, one per cluster (mirrors the aliased
# kubernetes.pcg / kubernetes.apps providers in aws/4-dns-tls/private/4.2).

terraform {
  required_version = ">= 1.3"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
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
    key              = "pcg/azure/4.2-out-of-cluster-tls.tfstate"
    use_azuread_auth = true
  }
}

provider "azurerm" {
  features {}
}

provider "kubernetes" {
  alias                  = "pcg"
  host                   = data.azurerm_kubernetes_cluster.pcg.kube_config.0.host
  client_certificate     = base64decode(data.azurerm_kubernetes_cluster.pcg.kube_config.0.client_certificate)
  client_key             = base64decode(data.azurerm_kubernetes_cluster.pcg.kube_config.0.client_key)
  cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.pcg.kube_config.0.cluster_ca_certificate)
}

provider "kubernetes" {
  alias                  = "apps"
  host                   = data.azurerm_kubernetes_cluster.apps.kube_config.0.host
  client_certificate     = base64decode(data.azurerm_kubernetes_cluster.apps.kube_config.0.client_certificate)
  client_key             = base64decode(data.azurerm_kubernetes_cluster.apps.kube_config.0.client_key)
  cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.apps.kube_config.0.cluster_ca_certificate)
}
