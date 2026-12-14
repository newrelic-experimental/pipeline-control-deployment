# Flux Gateway Install Module Variables
# Mirrors aws/5-pcg/flux exactly -- defaults copied directly from the real
# AWS module's variables.tf (re-read for this build, not from memory).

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

# ─────────────────────────────────────────────────────────────────────────────
# Gateway configuration
# ─────────────────────────────────────────────────────────────────────────────

variable "pcg_values_file" {
  description = "Path to the single gateway Helm values file downloaded from the New Relic UI install flow (Flux mode shows ONE download, unlike Fluxless's two). REQUIRED -- no sensible default, since it contains your fleet's actual configuration and license key."
  type        = string
}

variable "pcg_wait_duration" {
  description = "Time to wait for Flux to deploy the gateway after Agent Control installs. Flux mode's wait is longer than Fluxless's because this module only waits for agent-control-bootstrap itself to report ready -- Flux then reconciles the actual gateway Helm release asynchronously, outside Terraform's visibility, so extra margin is needed."
  type        = string
  default     = "180s"
}

# ─────────────────────────────────────────────────────────────────────────────
# Chart version -- pin your own for reproducibility. Default is the version
# aws/5-pcg/flux was last validated against; agent-control-bootstrap updates
# frequently. Leave empty ("") to always fetch latest (not recommended for
# production).
# ─────────────────────────────────────────────────────────────────────────────

variable "agent_control_bootstrap_chart_version" {
  description = "Chart version for agent-control-bootstrap (Flux mode)."
  type        = string
  default     = "1.8.12"
}

# ─────────────────────────────────────────────────────────────────────────────
# Namespace configuration
# ─────────────────────────────────────────────────────────────────────────────

variable "create_agent_control_namespace" {
  description = "Create the Agent Control namespace ('newrelic-agent-control'). Default true -- this module owns it, unlike the gateway namespace below."
  type        = bool
  default     = true
}

variable "create_pcg_namespace" {
  description = "Create the gateway namespace ('newrelic'). Default false -- the 4.3-pcg-certificate module already creates it. Only set true if skipping that module or bringing your own TLS setup that doesn't create the namespace."
  type        = bool
  default     = false
}

variable "agent_control_namespace" {
  description = "Namespace for Agent Control / Flux itself -- separate from the gateway's own namespace."
  type        = string
  default     = "newrelic-agent-control"
}

variable "pcg_namespace" {
  description = "Namespace for the Pipeline Control gateway. Must match 4.3-pcg-certificate's pcg_namespace and azure/3-ingress/nginx's namespace."
  type        = string
  default     = "newrelic"
}

variable "tags" {
  description = "Additional labels (Kubernetes objects use labels, not Azure tags, but kept for naming consistency with other modules)."
  type        = map(string)
  default     = {}
}

# ─────────────────────────────────────────────────────────────────────────────
# Out-of-cluster only -- AGIC Ingress object. Defaulted off; irrelevant to
# the current intra-cluster focus, where azure/3-ingress/nginx is the front
# door instead.
# ─────────────────────────────────────────────────────────────────────────────

variable "create_agic_ingress" {
  description = "Out-of-cluster only: create the Ingress object AGIC (azure/3-ingress/agic) watches. Intra-cluster users leave this false."
  type        = bool
  default     = false
}

variable "pcg_hostname" {
  description = "Hostname for the AGIC Ingress object. Only used when create_agic_ingress = true."
  type        = string
  default     = "pcg.internal.newrelic"
}

variable "pcg_service_name" {
  description = "Name of the gateway Service the Ingress routes to. This Service is created by Flux via agent-control-bootstrap. Convention: 'pipeline-control-gateway'."
  type        = string
  default     = "pipeline-control-gateway"
}

variable "pcg_otlp_http_port" {
  description = "Gateway OTLP HTTP port. Ingress paths /v1/traces, /v1/metrics, /v1/logs route here."
  type        = number
  default     = 4318
}

variable "pcg_nr_receiver_port" {
  description = "Gateway NR-proprietary receiver port. Ingress paths /metric/v1, /v1/accounts/events, /agent_listener, and the catch-all / route here. Verified against the real chart: 80, not 8080."
  type        = number
  default     = 80
}

variable "pcg_agic_tls_secret_name" {
  description = "Out-of-cluster only: kubernetes.io/tls Secret AGIC reads for TLS termination. Must match pcg_tls_secret_name from 4-dns-tls/private/4.2-out-of-cluster-tls."
  type        = string
  default     = "pcg-agic-tls-secret"
}

variable "create_private_dns_record" {
  description = "Out-of-cluster only: create the Private DNS A-record for pcg_hostname pointing at appgw_private_ip."
  type        = bool
  default     = false
}

variable "private_dns_zone_name" {
  description = "Private DNS zone from 4.1 (zone_name output). Required when create_private_dns_record = true."
  type        = string
  default     = "internal.newrelic"
}

variable "private_dns_zone_resource_group_name" {
  description = "Resource group of the private DNS zone (4.1's dns_resource_group_name output). Empty defaults to the module's resource group."
  type        = string
  default     = ""
}

variable "appgw_private_ip" {
  description = "Static private frontend IP of Application Gateway (module 3-ingress/agic's private_frontend_ip output). Required when create_private_dns_record = true."
  type        = string
  default     = ""
}

variable "ingress_class_name" {
  description = "BYO ingress: IngressClass the gateway Ingress uses. Default is AGIC's class (module 3). Set to e.g. 'nginx' to use your own controller (and set ingress_annotations to match)."
  type        = string
  default     = "azure-application-gateway"
}

variable "ingress_annotations" {
  description = "BYO ingress: annotations for the gateway Ingress. Empty (default) uses the Application Gateway annotations (HTTP backend, ssl-redirect). When non-empty, REPLACES them entirely, so include everything your controller needs."
  type        = map(string)
  default     = {}
}

# ─────────────────────────────────────────────────────────────────────────────
# Out-of-cluster only -- optional internal load balancer for OTLP gRPC
# (see grpc-internal-lb.tf). Off by default.
# ─────────────────────────────────────────────────────────────────────────────

variable "create_grpc_internal_lb" {
  description = "Create an Azure internal (layer 4) load balancer Service to the gateway's OTLP gRPC port 4317, plus a private DNS record. Application Gateway cannot carry gRPC, so this is the out-of-cluster gRPC path. Plaintext, VNet-internal only."
  type        = bool
  default     = false
}

variable "grpc_hostname" {
  description = "Hostname senders use for gRPC; must be inside private_dns_zone_name. Only used when create_grpc_internal_lb = true."
  type        = string
  default     = "pcg-grpc.internal.newrelic"
}

variable "grpc_lb_subnet_name" {
  description = "Subnet for the internal load balancer's private IP. Leave empty to use the AKS cluster's node subnet. The cluster identity needs network permissions on the subnet if it is a custom one."
  type        = string
  default     = ""
}

variable "grpc_target_service_name" {
  description = "Name of the gateway Service whose pod selector the gRPC load balancer copies. Keep the default even when a proxy (Kong/NGINX) is layered, because gRPC bypasses it."
  type        = string
  default     = "pipeline-control-gateway"
}
