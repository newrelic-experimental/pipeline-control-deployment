# Cluster Issuer Module Variables
# Mirrors aws/4-dns-tls/cert-manager/4.2-cluster-issuer exactly -- these are
# pure cert-manager custom resources, not cloud-specific.

variable "cluster_name" {
  description = "Name of the AKS cluster from module 2."
  type        = string
  default     = "pcg-cluster"
}

variable "vnet_name" {
  description = "Naming prefix used by module 1. Leave empty to default to cluster_name."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "Name of the Resource Group from module 1. Leave empty to default to '<name>-rg'."
  type        = string
  default     = ""
}

variable "namespace" {
  description = "Namespace cert-manager runs in (from 4.1-installer) -- the internal CA's certificate/secret live here."
  type        = string
  default     = "cert-manager"
}

variable "create_internal_ca" {
  description = "Whether to create the self-signed bootstrap issuer, the internal CA certificate, and the real internal-ca-issuer. Set false for BYO -- if you already have a CA issuer, point 4.3-pcg-certificate's issuer_name at it directly instead of applying this module."
  type        = bool
  default     = true
}

variable "create_root_certificate" {
  description = "Whether cert-manager generates the root CA (selfsigned-issuer + internal-ca Certificate). Set false to restore a root from the Key Vault backup: create the Secret first with ../4.4-root-ca-backup/scripts/restore-root-ca.sh, and only the ClusterIssuer is created here."
  type        = bool
  default     = true
}

variable "ca_name" {
  description = "Name of the internal CA Certificate object."
  type        = string
  default     = "internal-ca"
}

variable "ca_common_name" {
  description = "Common Name on the internal CA certificate."
  type        = string
  default     = "Pipeline Control Internal CA"
}

variable "ca_secret_name" {
  description = "Name of the Secret holding the internal CA's certificate + private key. Consumed by 4.3-pcg-certificate to export the CA bundle for apps to trust."
  type        = string
  default     = "internal-ca-secret"
}

variable "issuer_name" {
  description = "Name of the real, reusable ClusterIssuer (backed by the internal CA) that 4.3-pcg-certificate signs the gateway's certificate with."
  type        = string
  default     = "internal-ca-issuer"
}

variable "publish_ca_public_bundle" {
  description = "Create the trust-manager Bundle that publishes the root CA's public certificate as a ConfigMap (needs trust-manager from 4.1-installer). Required by 4.3-pcg-certificate's CA export and by private/4.2-out-of-cluster-tls with ca_source = \"cert-manager\". Set false if your CA Secret is NOT in `namespace` (a Bundle can only read Secrets from trust-manager's trust namespace) and you create the ConfigMap yourself."
  type        = bool
  default     = true
}

variable "ca_public_configmap_name" {
  description = "Name of the Bundle and of the ConfigMap it writes (key ca.crt, public certificate only) in `namespace`. 4.3 and private/4.2 read it under the same name."
  type        = string
  default     = "pcg-ca-public"
}

variable "tags" {
  description = "Additional labels (Kubernetes objects use labels, not Azure tags, but kept for naming consistency with other modules)."
  type        = map(string)
  default     = {}
}
