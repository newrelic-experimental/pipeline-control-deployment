# Azure Intra-cluster NGINX Module Variables
# Mirrors aws/3-ingress/reverse-proxy-within-cluster/nginx's variables almost
# exactly -- the proxy config itself is pure Kubernetes/nginx, not cloud-specific.

variable "cluster_name" {
  description = "Name of the AKS cluster from module 2 that this proxy is installed into."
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

# ─────────────────────────────────────────────────────────────────────────────
# NGINX configuration
# ─────────────────────────────────────────────────────────────────────────────

variable "namespace" {
  description = "Namespace for the NGINX deployment."
  type        = string
  default     = "newrelic"
}

variable "service_name" {
  description = "Name of the NGINX service."
  type        = string
  default     = "pcg-nginx"
}

variable "replicas" {
  description = "Number of NGINX replicas."
  type        = number
  default     = 2
}

variable "nginx_image" {
  description = "NGINX Docker image."
  type        = string
  default     = "nginx:1.25-alpine"
}

variable "resources" {
  description = "Resource requests and limits."
  type = object({
    requests = object({
      cpu    = string
      memory = string
    })
    limits = object({
      cpu    = string
      memory = string
    })
  })
  default = {
    requests = {
      cpu    = "100m"
      memory = "128Mi"
    }
    limits = {
      cpu    = "500m"
      memory = "512Mi"
    }
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# TLS configuration
# ─────────────────────────────────────────────────────────────────────────────

variable "nginx_tls_enabled" {
  description = "Whether NGINX terminates TLS directly (port 443), mounting tls_secret_name. Default true (intra-cluster: NGINX terminates TLS with the cert-manager certificate from module 4.3, which must already have created tls_secret_name, otherwise NGINX crash-loops on the missing Secret mount). Set to false when something in front of NGINX terminates TLS (for example Application Gateway in layered mode); then the 443 server block is omitted, the tls-certs volume is not mounted and the Service does not expose port 443. Matches aws/3-ingress's equivalent module."
  type        = bool
  default     = true
}

variable "tls_secret_name" {
  description = "Name of the Kubernetes secret containing the TLS certificate. Only read when nginx_tls_enabled = true."
  type        = string
  default     = "pcg-tls-secret"
}

variable "pcg_hostname" {
  description = "Hostname apps use to reach the gateway. Defaults to the Kubernetes-native Service DNS name -- no custom DNS needed for intra-cluster. Used in nginx.conf server_name (TLS SNI matching) and in outputs."
  type        = string
  default     = "pcg-nginx.newrelic.svc.cluster.local"
}

# ─────────────────────────────────────────────────────────────────────────────
# Gateway backend configuration -- NGINX's UPSTREAM, i.e. what it forwards to.
# Port defaults verified against the real public pipeline-control-gateway
# chart (pinned 2.5.0): nr-http exposes Service port 80 (not 8080 -- that's
# only the pod's internal target port), otlp-http 4318, otlp-grpc 4317.
# ─────────────────────────────────────────────────────────────────────────────

variable "pcg_namespace" {
  description = "Namespace where the gateway (module 5) is deployed."
  type        = string
  default     = "newrelic"
}

variable "pcg_upstream_service_name" {
  description = "K8s Service name NGINX's upstream directives forward to -- the gateway's Service (default 'pipeline-control-gateway', matching the real chart's fullnameOverride)."
  type        = string
  default     = "pipeline-control-gateway"
}

variable "pcg_upstream_otlp_http_port" {
  description = "Gateway OTLP HTTP receiver port."
  type        = number
  default     = 4318
}

variable "pcg_upstream_otlp_grpc_port" {
  description = "Gateway OTLP gRPC receiver port."
  type        = number
  default     = 4317
}

variable "pcg_upstream_nr_receiver_port" {
  description = "Gateway NR-proprietary receiver Service port. The real chart exposes this as 80 (mapping internally to the pod's container port 8080) -- not 8080 directly on the Service."
  type        = number
  default     = 80
}

variable "pcg_health_port" {
  description = "Gateway health check port."
  type        = number
  default     = 13133
}

variable "tags" {
  description = "Additional labels applied as tags on the Deployment/Service (Kubernetes objects use labels, not Azure tags, but kept for naming consistency with other modules)."
  type        = map(string)
  default     = {}
}
