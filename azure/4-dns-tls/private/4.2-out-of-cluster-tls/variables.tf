# Out-of-Cluster TLS Module Variables
# Mirrors aws/4-dns-tls/private/4.2-out-of-cluster-tls, minus the ACM-PCA
# and ACM import pieces (AGIC reads certs from a Kubernetes Secret).

variable "pcg_cluster_name" {
  description = "Name of the gateway (pcg) AKS cluster from module 2."
  type        = string
  default     = "pcg-cluster"
}

variable "apps_cluster_name" {
  description = "Name of the apps AKS cluster from module 2."
  type        = string
  default     = "apps-cluster"
}

variable "vnet_name" {
  description = "Naming prefix used by module 1. Leave empty to default to pcg_cluster_name. Only used to derive the default resource group."
  type        = string
  default     = ""
}

variable "pcg_resource_group_name" {
  description = "Resource Group of the pcg cluster. Leave empty to default to '<name>-rg' (module 1's shared RG)."
  type        = string
  default     = ""
}

variable "apps_resource_group_name" {
  description = "Resource Group of the apps cluster. Leave empty to use the same group as the pcg cluster (shared VNet topology)."
  type        = string
  default     = ""
}

variable "pcg_hostname" {
  description = "Hostname apps use to reach the gateway; becomes the server certificate's CN/SAN. Must be inside the private DNS zone from 4.1 (see its example_pcg_hostname output)."
  type        = string
  default     = "pcg.internal.newrelic"
}

variable "ca_source" {
  description = "Where the CA and server cert come from. \"cert-manager\" (default): cert-manager in the pcg cluster owns the CA and server cert (modules cert-manager/4.1-installer, 4.2-cluster-issuer, 4.3-pcg-certificate, which must be applied first); this module only copies the CA's public cert to the apps cluster, so no private key touches Terraform state. \"terraform\": this module generates (or uses your BYO) CA and signs the server cert; the private keys end up in Terraform state and the certs are not renewed automatically."
  type        = string
  default     = "cert-manager"

  validation {
    condition     = contains(["terraform", "cert-manager"], var.ca_source)
    error_message = "ca_source must be \"terraform\" or \"cert-manager\"."
  }
}

variable "cert_manager_ca_configmap_name" {
  description = "ca_source = \"cert-manager\" only: ConfigMap in the pcg cluster holding cert-manager's root CA PUBLIC certificate under key ca.crt, published by the trust-manager Bundle in 4.2-cluster-issuer (its ca_public_configmap_name)."
  type        = string
  default     = "pcg-ca-public"
}

variable "cert_manager_ca_configmap_namespace" {
  description = "ca_source = \"cert-manager\" only: namespace of that ConfigMap (trust-manager's trust namespace, normally cert-manager)."
  type        = string
  default     = "cert-manager"
}

variable "ca_cert_pem" {
  description = "BYO CA: PEM of your own CA certificate (e.g. from corporate PKI). Use together with ca_private_key_pem; the server cert is then signed by this CA instead of a generated one. If your CA has intermediates, put the full chain here (it is appended to the server cert and published to apps). Leave both empty to generate a self-signed CA."
  type        = string
  default     = ""
}

variable "ca_private_key_pem" {
  description = "BYO CA: PEM of the private key for ca_cert_pem. Sensitive; ends up in Terraform state, so use a protected backend."
  type        = string
  default     = ""
  sensitive   = true
}

variable "cert_validity_days" {
  description = "Validity of the server certificate in days."
  type        = number
  default     = 397
}

variable "ca_validity_years" {
  description = "Validity of the generated self-signed root CA in years. Ignored when a BYO CA is supplied."
  type        = number
  default     = 10
}

variable "pcg_tls_secret_name" {
  description = "Name of the kubernetes.io/tls Secret written to the pcg cluster. Must match pcg_agic_tls_secret_name in module 5. Deliberately differs from the intra-cluster NGINX secret ('pcg-tls-secret')."
  type        = string
  default     = "pcg-agic-tls-secret"
}

variable "pcg_namespace" {
  description = "Namespace in the pcg cluster for the server cert Secret (the gateway's namespace)."
  type        = string
  default     = "newrelic"
}

variable "create_pcg_namespace" {
  description = "Whether to create pcg_namespace in the pcg cluster. True if module 5 hasn't run yet."
  type        = bool
  default     = true
}

variable "apps_ca_bundle_secret_name" {
  description = "Name of the CA-bundle Secret written to the apps cluster."
  type        = string
  default     = "pcg-ca-bundle"
}

variable "apps_namespace" {
  description = "Namespace in the apps cluster for the CA-bundle Secret."
  type        = string
  default     = "default"
}

variable "create_apps_namespace" {
  description = "Whether to create apps_namespace in the apps cluster. Leave false for 'default'."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Unused by the Kubernetes/TLS resources; kept for interface parity with other modules."
  type        = map(string)
  default     = {}
}
