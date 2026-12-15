# Gateway Certificate Module Variables
# Mirrors aws/4-dns-tls/cert-manager/4.3-pcg-certificate -- the Certificate
# resource and SAN list are pure cert-manager/Kubernetes, not cloud-specific.
# Skip this module if you already have certificates for the gateway (BYO).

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

variable "create_namespace" {
  description = "Whether to create pcg_namespace. Usually true -- this is typically the first module to need the gateway's namespace, since 5-pcg hasn't run yet when this applies."
  type        = bool
  default     = true
}

variable "pcg_namespace" {
  description = "Namespace the gateway (module 5) will be deployed into."
  type        = string
  default     = "newrelic"
}

# Legacy/BYO -- kept for parity with aws/4-dns-tls/cert-manager/4.3-pcg-certificate.
# Default intra-cluster usage relies on the k8s Service DNS SANs below instead.
variable "pcg_subdomain" {
  description = "Subdomain for a friendly internal hostname, if you have your own DNS (BYO). Not needed for the default intra-cluster setup, which relies on Kubernetes Service DNS instead."
  type        = string
  default     = "pcg"
}

variable "internal_domain" {
  description = "Internal domain for the friendly hostname above (BYO only)."
  type        = string
  default     = "internal.newrelic"
}

variable "nginx_service_name" {
  description = "NGINX proxy's Service name (from azure/3-ingress/nginx) -- included in the certificate's SANs."
  type        = string
  default     = "pcg-nginx"
}

variable "nginx_namespace" {
  description = "Namespace NGINX is deployed into."
  type        = string
  default     = "newrelic"
}

# Kept for parity with the AWS repo's Kong option, even though no Azure Kong
# module exists yet -- harmless to include in the SAN list either way.
variable "kong_service_name" {
  description = "Kong proxy's Service name, if using Kong instead of NGINX. Included in the certificate's SANs regardless, for parity with the AWS repo."
  type        = string
  default     = "pcg-kong-kong-proxy"
}

variable "kong_namespace" {
  description = "Namespace Kong is deployed into. Falls back to nginx_namespace when unset."
  type        = string
  default     = ""
}

variable "certificate_name" {
  description = "Name of the gateway's Certificate object."
  type        = string
  default     = "pcg-certificate"
}

variable "secret_name" {
  description = "Name of the Secret the gateway's certificate + key are written to. This is what azure/3-ingress/nginx's tls_secret_name must match."
  type        = string
  default     = "pcg-tls-secret"
}

variable "certificate_duration" {
  description = "Duration of the gateway certificate (e.g., 8760h = 1 year). Short-lived on purpose -- unlike the internal CA, a leaked gateway cert is contained and routinely rotated."
  type        = string
  default     = "8760h"
}

variable "certificate_renew_before" {
  description = "Renew the certificate this long before it expires."
  type        = string
  default     = "720h"
}

variable "issuer_name" {
  description = "Name of the ClusterIssuer to sign this certificate with. Defaults to 4.2-cluster-issuer's output -- pass it directly in a real apply chain rather than relying on both modules' defaults happening to match."
  type        = string
  default     = "internal-ca-issuer"
}

variable "issuer_kind" {
  description = "Kind of the issuer -- ClusterIssuer (default) or a namespaced Issuer."
  type        = string
  default     = "ClusterIssuer"
}

variable "ca_secret_name" {
  description = "Name of the Secret holding the internal CA (from 4.2-cluster-issuer), used to export the CA bundle for apps to trust. Set to \"\" to skip creating the CA bundle Secret entirely. The CA cert itself is read from the ConfigMap named by ca_public_configmap_name."
  type        = string
  default     = "internal-ca-secret"
}

variable "ca_public_configmap_name" {
  description = "Name of the ConfigMap (key ca.crt, public certificate only) published by the trust-manager Bundle in 4.2-cluster-issuer (its ca_public_configmap_name). With your own CA, create a ConfigMap of this shape yourself."
  type        = string
  default     = "pcg-ca-public"
}

variable "ca_public_configmap_namespace" {
  description = "Namespace of that ConfigMap (trust-manager's trust namespace, normally the cert-manager namespace)."
  type        = string
  default     = "cert-manager"
}

variable "additional_dns_names" {
  description = "Any extra DNS names (SANs) to include on the certificate, beyond the standard Service DNS set."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Additional labels (Kubernetes objects use labels, not Azure tags, but kept for naming consistency with other modules)."
  type        = map(string)
  default     = {}
}
