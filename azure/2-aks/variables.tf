# Azure AKS Module Variables
#
# Naming mirrors azure/1-network and, in turn, aws/2-eks: cluster_name drives
# naming and is also the BYO lookup key into module 1's resources unless IDs
# are passed directly.

variable "cluster_name" {
  description = "Name of this AKS cluster. Also used, together with vnet_name, to look up module 1's node subnet by name when node_subnet_id is left empty."
  type        = string
  default     = "pcg-cluster"
}

variable "vnet_name" {
  description = "Naming prefix used by module 1 (azure/1-network) for the VNet this cluster's subnet lives in. Leave empty to default to cluster_name -- must match whatever module 1 actually used. Only relevant when node_subnet_id is left empty (BYO lookup path)."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "Name of the Resource Group from module 1 (azure/1-network) that this cluster is placed into. Leave empty to default to '<name>-rg', matching module 1's own default."
  type        = string
  default     = ""
}

variable "location" {
  description = "Azure region. Must match module 1's location."
  type        = string
  default     = "eastus"
}

variable "service_cidr" {
  description = "CIDR for AKS's internal Kubernetes Service network (ClusterIP resolution only -- never routed on the real VNet). Must NOT overlap module 1's vnet_cidr or anything else routable; Azure rejects cluster creation outright on overlap. Default assumes module 1's default 10.0.0.0/16 VNet -- override both this and dns_service_ip together if you changed that."
  type        = string
  default     = "172.16.0.0/16"
}

variable "dns_service_ip" {
  description = "IP address for AKS's internal cluster DNS service. Must fall inside service_cidr -- by convention, the .10 address of that range."
  type        = string
  default     = "172.16.0.10"
}

variable "node_subnet_id" {
  description = "ID of the subnet AKS nodes are placed into. Leave empty to look it up by name from module 1's output convention ('<name>-<cluster_name>-nodes'). Set explicitly for BYO scenarios, or to pass module 1's node_subnet_ids[cluster_name] output directly."
  type        = string
  default     = ""
}

variable "kubernetes_version" {
  description = "Kubernetes version for AKS. Leave empty (\"\") to let Azure use its current default supported version -- unlike aws/2-eks, which pins an explicit version, this avoids pinning to a version that may age out of support in a given region before this module is revisited."
  type        = string
  default     = ""
}

variable "availability_zones" {
  description = "Availability zones the default node pool's VMs are spread across. This is the setting that actually spreads AKS *nodes* across zones -- unlike AWS, where zone placement follows subnet choice, Azure nodes draw from one regional subnet (module 1) regardless of zone, and this is the explicit property that controls zone spread. NOTE: this alone does not guarantee *pods* are spread across zones too -- that requires topologySpreadConstraints set on each Deployment, configured in module 5, not here."
  type        = list(string)
  default     = ["1", "2", "3"]
}

variable "node_pool" {
  description = "Configuration for the default (and only mandatory) node pool."
  type = object({
    vm_size             = string
    os_disk_size_gb     = number
    enable_auto_scaling = bool
    node_count          = number
    min_count           = number
    max_count           = number
  })
  default = {
    vm_size             = "Standard_D4s_v3"
    os_disk_size_gb     = 30
    enable_auto_scaling = true
    node_count          = 3
    min_count           = 3
    max_count           = 6
  }
}

variable "extra_node_pools" {
  description = "Additional node pools beyond the default one, keyed by pool name. Mirrors aws/2-eks's node_groups map -- empty by default, same as AWS defaulting to a single 'general' group."
  type = map(object({
    vm_size             = string
    os_disk_size_gb     = number
    enable_auto_scaling = bool
    node_count          = number
    min_count           = number
    max_count           = number
  }))
  default = {}
}

variable "private_cluster_enabled" {
  description = "Whether the AKS API server is reachable only privately (no public endpoint at all). Secure default: the API server must be restricted, so set EITHER this to true (you must be able to reach the cluster privately -- VPN, peered VNet, runner inside the VNet -- to run Terraform) OR api_server_authorized_ip_ranges to your admin CIDR(s). Leaving both unset fails the plan unless allow_unrestricted_api_server = true."
  type        = bool
  default     = false
}

variable "api_server_authorized_ip_ranges" {
  description = "CIDR blocks allowed to reach the AKS API server's public endpoint, for example [\"203.0.113.10/32\"] (the machine that runs Terraform must be included). Only meaningful when private_cluster_enabled = false. Required (or set private_cluster_enabled = true) unless allow_unrestricted_api_server = true. 0.0.0.0/0 is rejected: use allow_unrestricted_api_server to open the endpoint on purpose."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.api_server_authorized_ip_ranges, "0.0.0.0/0")
    error_message = "0.0.0.0/0 would leave the API server open to the internet. Set allow_unrestricted_api_server = true if that is intended, or list your admin CIDR(s)."
  }
}

variable "authorize_nat_gateway_egress" {
  description = "Also authorize the public IP(s) of module 1's NAT gateway (named \"<vnet_name>-nat\") on the API server. The nodes reach the API server through it, so with IP restrictions and without it they cannot register and the cluster fails (VMExtensionError_K8SAPIServerConnFail). Only applies when module 1's network is used (node_subnet_id empty) and api_server_authorized_ip_ranges is set. Set false if module 1 was applied with enable_nat_gateway = false; with your own subnet (node_subnet_id) add your nodes' egress IPs to api_server_authorized_ip_ranges yourself."
  type        = bool
  default     = true
}

variable "allow_unrestricted_api_server" {
  description = "Explicit opt-out of the secure default. true allows a public API server with no authorized IP ranges (reachable from the whole internet, protected only by Entra ID / certificates). Leave false in production. Takes effect when the cluster is created; the provider cannot clear ranges on an existing cluster (use `az aks update --api-server-authorized-ip-ranges \"\"`)."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Additional tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}
