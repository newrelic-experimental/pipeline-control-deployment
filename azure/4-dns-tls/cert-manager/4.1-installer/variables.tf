# cert-manager Installer Module Variables
# Mirrors aws/4-dns-tls/cert-manager/4.1-installer -- cert-manager is pure
# Helm + CRDs, not cloud-specific at all.

variable "cluster_name" {
  description = "Name of the AKS cluster from module 2 that cert-manager is installed into."
  type        = string
  default     = "pcg-cluster"
}

variable "vnet_name" {
  description = "Naming prefix used by module 1. Leave empty to default to cluster_name -- only used to resolve resource_group_name's default."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "Name of the Resource Group from module 1. Leave empty to default to '<name>-rg'."
  type        = string
  default     = ""
}

variable "namespace" {
  description = "Namespace cert-manager is installed into."
  type        = string
  default     = "cert-manager"
}

variable "create_namespace" {
  description = "Whether to create the namespace. Set false for BYO -- if your org already runs cert-manager cluster-wide, skip this entire module instead."
  type        = bool
  default     = true
}

variable "install_trust_manager" {
  description = "Install trust-manager next to cert-manager. It publishes the root CA's PUBLIC certificate as a ConfigMap (a Bundle created by 4.2-cluster-issuer), which private/4.2-out-of-cluster-tls and 4.3-pcg-certificate read natively. Set false only if trust-manager is already installed in the same trust namespace (BYO) or you do not use the cert-manager CA export."
  type        = bool
  default     = true
}

variable "trust_manager_version" {
  description = "Chart version for trust-manager (https://charts.jetstack.io). Pinned to the release contemporary with the default cert-manager_version; bump both together and re-run the cert-manager test cases. Needs Kubernetes >= 1.25."
  type        = string
  default     = "v0.13.0"
}

variable "cert_manager_version" {
  description = "Chart version for cert-manager. Leave empty (\"\") to always fetch the latest chart at apply time (not recommended for production -- pin an explicit version once validated)."
  type        = string
  default     = "v1.16.2"
}

variable "tags" {
  description = "Additional labels (Kubernetes objects use labels, not Azure tags, but kept for naming consistency with other modules)."
  type        = map(string)
  default     = {}
}
