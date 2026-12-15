# Fluxless Gateway Install Module Variables
#
# Fluxless installs two Helm charts directly (no Flux, no cluster-admin):
#   1. agent-control-deployment -- namespace-scoped, fetches fleet config
#   2. pipeline-control-gateway -- the actual gateway (Deployment or
#      DaemonSet, controlled entirely by pcg_values_file, no Terraform
#      branching needed)
#
# Chart versions/repository verified against the real public chart earlier
# in this build -- pipeline-control-gateway pinned 2.5.0, confirmed to ship
# no ingress logic of its own (ClusterIP Service only).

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

variable "create_pcg_namespace" {
  description = "Whether to create pcg_namespace. Defaults to false -- module 4.3-pcg-certificate already creates it (it needs the namespace to exist first, for the TLS Secret). Set true only if skipping 4.3 or bringing your own TLS setup that doesn't create the namespace."
  type        = bool
  default     = false
}

variable "pcg_namespace" {
  description = "Namespace the gateway is deployed into. Must match 4.3-pcg-certificate's pcg_namespace and azure/3-ingress/nginx's namespace."
  type        = string
  default     = "newrelic"
}

variable "agent_control_chart_version" {
  description = "Chart version for agent-control-deployment. Defaults to the version validated in the AWS reference repo at the time this module was written. Set to \"\" to fetch latest."
  type        = string
  default     = "1.7.17"
}

variable "pcg_chart_version" {
  description = "Chart version for pipeline-control-gateway. Defaults to the exact version verified against the real public chart (confirmed: no ingress templates, ClusterIP-only Service, ports nr-http=80/8080, otlp-http=4318, otlp-grpc=4317). Set to \"\" to fetch latest."
  type        = string
  default     = "2.5.0"
}

variable "agent_control_values_file" {
  description = "Path to the agent-control-deployment values.yaml downloaded from the New Relic install wizard (Fluxless mode shows TWO downloads -- this is the first). REQUIRED -- no sensible default exists, since it contains your fleet's actual configuration and license key."
  type        = string
}

variable "pcg_values_file" {
  description = "Path to the pipeline-control-gateway values.yaml downloaded from the New Relic install wizard (the second of the two Fluxless downloads). REQUIRED -- same reasoning as agent_control_values_file."
  type        = string
}

variable "agent_control_wait_duration" {
  description = "Safety-margin wait after agent-control-deployment installs, before the gateway chart installs. Helm's own wait=true handles most of this; this adds extra margin on slower clusters."
  type        = string
  default     = "30s"
}

variable "pcg_wait_duration" {
  description = "Safety-margin wait after the gateway chart installs, before anything downstream (e.g. azure/3-ingress/nginx) references its Service."
  type        = string
  default     = "30s"
}

# ─────────────────────────────────────────────────────────────────────────────
# Out-of-cluster only -- AGIC Ingress object. Left off by default; the
# current focus is the intra-cluster topology, where azure/3-ingress/nginx
# is the front door instead and none of this applies.
# ─────────────────────────────────────────────────────────────────────────────

variable "create_agic_ingress" {
  description = "Whether to create the Ingress object AGIC watches (module 3-ingress/agic's Application Gateway). Leave false for the intra-cluster topology -- NGINX (azure/3-ingress/nginx) is the front door there instead, and this Ingress object is irrelevant to it."
  type        = bool
  default     = false
}

variable "pcg_hostname" {
  description = "Hostname for the AGIC Ingress object (out-of-cluster only)."
  type        = string
  default     = "pcg.internal.newrelic"
}

variable "pcg_service_name" {
  description = "Name of the gateway's Service that the Ingress routes to (out-of-cluster only). Matches the real chart's fullnameOverride."
  type        = string
  default     = "pipeline-control-gateway"
}

variable "pcg_otlp_http_port" {
  description = "Gateway Service port for OTLP HTTP (out-of-cluster only)."
  type        = number
  default     = 4318
}

variable "pcg_otlp_grpc_port" {
  description = "Gateway Service port for OTLP gRPC (out-of-cluster only)."
  type        = number
  default     = 4317
}

variable "pcg_nr_receiver_port" {
  description = "Gateway Service port for NR-proprietary traffic (out-of-cluster only). Verified against the real chart: 80, not 8080."
  type        = number
  default     = 80
}

variable "tags" {
  description = "Additional labels (Kubernetes objects use labels, not Azure tags, but kept for naming consistency with other modules)."
  type        = map(string)
  default     = {}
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
