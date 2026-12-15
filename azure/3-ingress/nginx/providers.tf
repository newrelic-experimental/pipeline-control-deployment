# Provider configuration for the Azure intra-cluster NGINX module

terraform {
  required_version = ">= 1.3"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36" # pinned same as AWS's nginx/kong modules -- 2.37.0 has an
      # identity-tracking bug against state written by older provider versions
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
    key              = "pcg/azure/3-ingress-nginx.tfstate"
    use_azuread_auth = true
  }
}

provider "azurerm" {
  features {}
}

# Configured by looking up module 2's cluster directly -- same pattern used
# in module 2 (BYO subnet lookup) and the AGIC module.
provider "kubernetes" {
  host                   = data.azurerm_kubernetes_cluster.selected.kube_config.0.host
  client_certificate     = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.client_certificate)
  client_key             = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.client_key)
  cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.selected.kube_config.0.cluster_ca_certificate)
}
