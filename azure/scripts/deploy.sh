#!/usr/bin/env bash
#
# Pipeline Control gateway (Azure) — Guided Install (scaffold)
#
# Interactive helper that:
#   1. Prompts for the topology (out-of-cluster OR intra-cluster)
#   2. Optionally walks through a BYO checklist (skip modules you already
#      have infra for — VNet, AKS, cert-manager, ingress, private DNS zone, CA)
#   3. Writes the correct tfvars file(s) at azure/*.tfvars
#   4. Prints the terraform apply commands you need to run
#
# It does NOT run terraform apply for you — module-by-module apply is a manual
# step per azure/README.md. This scaffold saves you the tfvars templating and
# tells you which modules to skip for BYO. Mirrors aws/scripts/deploy.sh.
#
# Scripts live at azure/scripts/ but this script auto-cd's to the repo root, so
# invoke it however you like:
#   ./azure/scripts/deploy.sh
#   bash azure/scripts/deploy.sh
#   cd azure/scripts && ./deploy.sh
#
# Requires bash 3.2+ (macOS default is fine). printf %b is used instead of
# echo -e for portability.

set -euo pipefail

# ── styling ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { printf "%bℹ%b  %s\n" "$BLUE"   "$NC" "$*"; }
success() { printf "%b✓%b %s\n"  "$GREEN"  "$NC" "$*"; }
warn()    { printf "%b⚠%b %s\n"  "$YELLOW" "$NC" "$*"; }
die()     { printf "%b✗%b %s\n"  "$RED"    "$NC" "$*" >&2; exit 1; }

# ── locate repo root (script lives at azure/scripts/, so ../..) ──────────────
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

# ── prompt helpers ───────────────────────────────────────────────────────────
prompt() {
  local label="$1" default="$2" var prompt_str
  if [[ -n "$default" ]]; then
    prompt_str=$(printf "%b%s%b [%s]: " "$BLUE" "$label" "$NC" "$default")
    read -r -p "$prompt_str" var
    echo "${var:-$default}"
  else
    prompt_str=$(printf "%b%s%b: " "$BLUE" "$label" "$NC")
    read -r -p "$prompt_str" var
    echo "$var"
  fi
}

# prompt_required — re-asks until non-empty (BYO values have no sane default).
prompt_required() {
  local label="$1" default="${2:-}" answer
  while :; do
    answer=$(prompt "$label" "$default")
    if [[ -n "$answer" ]]; then
      echo "$answer"
      return
    fi
    warn "  A value is required." >&2
  done
}

confirm() {
  local msg="$1" answer prompt_str
  prompt_str=$(printf "%b%s%b [y/N]: " "$YELLOW" "$msg" "$NC")
  read -r -p "$prompt_str" answer
  [[ "$answer" =~ ^[Yy] ]]
}

prompt_choice() {
  local label="$1" default="$2" opts="$3" answer prompt_str
  while :; do
    prompt_str=$(printf "%b%s%b [%s]: " "$BLUE" "$label" "$NC" "$default")
    read -r -p "$prompt_str" answer
    answer="${answer:-$default}"
    if [[ "|$opts|" == *"|$answer|"* ]]; then
      echo "$answer"
      return
    fi
    warn "Invalid choice. Expected one of: $(echo "$opts" | tr '|' ' ')"
  done
}

# should_write_tfvars — safe overwrite of an existing tfvars file.
# Returns 0 (write) if file missing, or if user approves overwrite (with
# timestamped backup). Returns 1 (skip write, keep existing) otherwise.
should_write_tfvars() {
  local target="$1" backup
  if [[ ! -f "$target" ]]; then
    return 0
  fi
  warn "$target already exists."
  if confirm "  Overwrite it? (existing will be backed up)"; then
    backup="${target}.bak-$(date +%Y%m%d-%H%M%S)"
    mv "$target" "$backup"
    info "  Backed up existing to $backup"
    echo
    return 0
  else
    info "  Keeping existing $target. Printed apply commands will still use it."
    echo
    return 1
  fi
}

# ── prerequisite check ───────────────────────────────────────────────────────
info "Checking for basic tools..."
for bin in terraform az kubectl; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    warn "$bin not found on PATH — you'll need it to run the module commands."
  fi
done
if command -v az >/dev/null 2>&1; then
  if SUB_NAME=$(az account show --query name -o tsv 2>/dev/null) && [[ -n "$SUB_NAME" ]]; then
    info "Azure subscription in use: $SUB_NAME"
    info "  (Terraform uses the az CLI login — 'az account set --subscription <id>' to change it.)"
  else
    warn "az is not logged in — run 'az login' before applying anything."
  fi
fi

# ── banner ───────────────────────────────────────────────────────────────────
echo
info "==================================================================="
info "  PIPELINE CONTROL GATEWAY GUIDED INSTALL (AZURE)"
info "  Writes tfvars + prints the terraform apply sequence."
info "  Does NOT run terraform for you — copy-paste the printed commands."
info "==================================================================="
echo

# ─── Step 0: topology ────────────────────────────────────────────────────────
info "Which topology are you deploying?"
info "  2 = intra-cluster — the workloads sending telemetry share the gateway's cluster."
info "      TLS via in-cluster cert-manager, NGINX or Kong reverse proxy. No Application"
info "      Gateway or private DNS. Simplest."
info "  1 = out-of-cluster (private DNS + private CA) — senders live outside the"
info "      cluster the gateway runs in. Two AKS clusters in one VNet, an internal"
info "      Application Gateway (AGIC), a Private DNS zone and a cert-manager CA"
info "      (or your own CA). Internal-only, no public exposure."
TOPOLOGY=$(prompt_choice "Topology" "2" "1|2")
echo

# ─── Step 1: common config ───────────────────────────────────────────────────
LOCATION=$(prompt "Azure region" "eastus")
echo
info "Node sizing:"
info "  t = test — Standard_D2s_v5, small node counts (cheap)"
info "  p = production — the modules' own defaults (3x Standard_D4s_v3, autoscaling)"
SIZING=$(prompt_choice "Node sizing" "t" "t|p")
echo
info "Availability zones: some subscriptions/regions have none, and AKS then fails."
if confirm "Does your region/subscription support availability zones (leave N if unsure)?"; then
  USE_ZONES="y"
else
  USE_ZONES=""
fi
echo

# ─── Step 2: BYO checklist (asked BEFORE topology-specific prompts, so we
# don't ask users to name things they won't create) ──────────────────────────
SKIP_NETWORK=""
SKIP_AKS=""
SKIP_CERT_MANAGER_INSTALLER=""
SKIP_PCG_CERTIFICATE=""
SKIP_AGIC=""
SKIP_DNS_ZONE=""
BYO_CA=""

BYO_RG=""
BYO_VNET_ID=""
BYO_NODE_SUBNET_PCG=""
BYO_NODE_SUBNET_APPS=""
BYO_APPGW_SUBNET_ID=""
BYO_PCG_CLUSTER=""
BYO_APPS_CLUSTER=""
BYO_ISSUER_NAME=""
BYO_CA_SECRET_NAME=""
BYO_CA_CONFIGMAP_NAME=""
BYO_CA_CONFIGMAP_NAMESPACE=""
BYO_TLS_SECRET_NAME=""
BYO_INGRESS_CLASS=""
BYO_INGRESS_IP=""
BYO_DNS_ZONE_NAME=""
BYO_DNS_ZONE_RG=""
BYO_CA_CERT_FILE=""
BYO_CA_KEY_FILE=""

info "==================================================================="
info "  BYO (Bring Your Own) infrastructure — asked first so subsequent"
info "  prompts skip questions about infra you're not creating"
info "==================================================================="
info "If you already have any of these — VNet, AKS cluster, cert-manager,"
info "ingress controller, Private DNS zone, CA — you can reuse them and"
info "skip those modules. Otherwise the modules will create them for you."
info "Details per module: the 'BYO' section of each module README."
echo

if confirm "Do you want to reuse any existing Azure infrastructure?"; then
  echo
  if confirm "BYO network — do you have an existing VNet + subnets to reuse (skips 1-network)?"; then
    SKIP_NETWORK="y"
    info "  📝 To list your VNets:  az network vnet list -o table"
    info "  📝 To list subnets:     az network vnet subnet list -g <rg> --vnet-name <vnet> -o table"
    BYO_VNET_ID=$(prompt_required "  VNet resource ID (/subscriptions/.../virtualNetworks/<name>)")
    echo
  fi

  if confirm "BYO AKS — do you have existing AKS cluster(s) to reuse (skips 2-aks)?"; then
    SKIP_AKS="y"
    info "  Requirements: local accounts enabled (the modules use the admin client"
    info "  certificate), API server reachable from here, and for out-of-cluster"
    info "  the OIDC issuer + Workload Identity enabled on the gateway cluster."
    info "  📝 To list your clusters:  az aks list -o table"
    if [[ "$TOPOLOGY" == "1" ]]; then
      BYO_PCG_CLUSTER=$(prompt_required "  Gateway cluster name")
      BYO_APPS_CLUSTER=$(prompt_required "  Apps (sender) cluster name")
    else
      BYO_PCG_CLUSTER=$(prompt_required "  Cluster name")
    fi
    echo
  fi

  if [[ -n "$SKIP_NETWORK" || -n "$SKIP_AKS" ]]; then
    info "Your existing resources live in a Resource Group the modules must be told about."
    BYO_RG=$(prompt_required "  Resource group name of the existing VNet / cluster(s)")
    echo
  fi

  if [[ -z "$SKIP_AKS" && -n "$SKIP_NETWORK" ]]; then
    info "AKS will be created in your existing VNet, so it needs the node subnet ID(s)."
    BYO_NODE_SUBNET_PCG=$(prompt_required "  Node subnet ID for the gateway cluster")
    if [[ "$TOPOLOGY" == "1" ]]; then
      BYO_NODE_SUBNET_APPS=$(prompt_required "  Node subnet ID for the apps cluster")
    fi
    echo
  fi

  if [[ "$TOPOLOGY" == "2" ]]; then
    if confirm "BYO cert-manager — do you have cert-manager + an issuer already (skips 4.1 + 4.2)?"; then
      SKIP_CERT_MANAGER_INSTALLER="y"
      info "  Needs cert-manager 1.13+."
      info "  📝 To find your issuer:  kubectl get clusterissuer"
      BYO_ISSUER_NAME=$(prompt_required "  Existing ClusterIssuer name")
      info "  📝 To find the CA Secret (contains ca.crt):"
      info "       kubectl get secret -A -o custom-columns=NAMESPACE:.metadata.namespace,NAME:.metadata.name,TYPE:.type | grep -Ei 'ca|tls'"
      BYO_CA_SECRET_NAME=$(prompt_required "  CA Secret name")
      info "  The CA's PUBLIC cert is read from a ConfigMap (key ca.crt), not from the Secret."
      info "  4.2 is skipped, so create it yourself (for example with a trust-manager Bundle)."
      BYO_CA_CONFIGMAP_NAME=$(prompt_required "  ConfigMap holding the CA public cert (key ca.crt)")
      BYO_CA_CONFIGMAP_NAMESPACE=$(prompt "  Namespace of that ConfigMap" "cert-manager")
      echo
    fi

    if confirm "BYO gateway TLS Secret — do you have a pre-made TLS Secret for the gateway (skips 4.3)?"; then
      SKIP_PCG_CERTIFICATE="y"
      info "  Your Secret must be type kubernetes.io/tls with keys tls.crt + tls.key, in the"
      info "  newrelic namespace, with SANs covering the NGINX Service DNS name."
      info "  The 'newrelic' namespace must already exist (your Secret lives there) — module 5"
      info "  leaves it alone by default (create_pcg_namespace = false), so nothing to set."
      warn "  Skipping 4.3 also skips 'pcg-ca-bundle', the CA senders use to verify the gateway."
      info "  Create it from your CA certificate if senders need it:"
      info "       kubectl -n newrelic create secret generic pcg-ca-bundle --from-file=ca.crt=<your-ca.pem> --from-file=pcg-ca.pem=<your-ca.pem>"
      BYO_TLS_SECRET_NAME=$(prompt "  Existing TLS secret name" "pcg-tls-secret")
      echo
    fi

  elif [[ "$TOPOLOGY" == "1" ]]; then
    if confirm "BYO ingress controller — do you have your own ingress/Application Gateway (skips 3-ingress/agic)?"; then
      SKIP_AGIC="y"
      info "  NOTE: reusing an existing Application Gateway / AGIC is not supported by"
      info "  module 3, so the gateway Ingress is pointed at YOUR controller instead."
      BYO_INGRESS_CLASS=$(prompt_required "  IngressClass name (e.g. nginx)")
      info "  Set 'ingress_annotations' in the generated tfvars if your controller needs"
      info "  different annotations than the Application Gateway defaults."
      BYO_INGRESS_IP=$(prompt_required "  Private IP the DNS record should point at")
      echo
    else
      if [[ -n "$SKIP_NETWORK" ]]; then
        info "  AGIC needs a dedicated, empty subnet for the Application Gateway."
        BYO_APPGW_SUBNET_ID=$(prompt_required "  Application Gateway subnet ID")
        echo
      fi
    fi

    if confirm "BYO Private DNS zone — do you have a zone already (skips 4.1)?"; then
      SKIP_DNS_ZONE="y"
      info "  The zone must be linked to the VNet(s) of both the gateway and the senders."
      info "  📝 To list zones:  az network private-dns zone list -o table"
      BYO_DNS_ZONE_NAME=$(prompt_required "  Zone name (e.g. internal.newrelic)")
      BYO_DNS_ZONE_RG=$(prompt_required "  Resource group of the zone")
      echo
    elif [[ -n "$SKIP_NETWORK" ]]; then
      info "  4.1 will create the zone and link it to your VNet (uses the VNet ID given earlier)."
      echo
    fi

    if confirm "BYO CA — do you have corporate PKI (CA cert + key) to sign the gateway cert?"; then
      BYO_CA="y"
      info "  4.2-out-of-cluster-tls still applies (issues the server cert and distributes"
      info "  trust to the sender cluster) but uses YOUR CA instead of cert-manager's."
      warn "  With your own CA the CA key and server key are stored in Terraform state."
      warn "  Use encrypted remote state (asked next) and restrict who can read it."
      BYO_CA_CERT_FILE=$(prompt_required "  Path to the CA certificate PEM")
      BYO_CA_KEY_FILE=$(prompt_required "  Path to the CA private key PEM")
      echo
    fi
  fi
else
  info "Greenfield: all modules will be applied."
  echo
fi

# ─── Step 3: topology-specific config (conditional on BYO answers) ──────────
CLUSTER_NAME=""
PCG_CLUSTER_NAME=""
APPS_CLUSTER_NAME=""
VNET_NAME=""
ZONE_NAME=""
PCG_HOSTNAME=""
PCG_MODE=""
PROXY=""
LAYERED=""
GRPC_LB=""
GRPC_HOSTNAME=""

if [[ "$TOPOLOGY" == "2" ]]; then
  if [[ -n "$BYO_PCG_CLUSTER" ]]; then
    CLUSTER_NAME="$BYO_PCG_CLUSTER"
  else
    CLUSTER_NAME=$(prompt "AKS cluster name" "pcg-cluster")
  fi
  RG_NAME="${BYO_RG:-${CLUSTER_NAME}-rg}"
  echo

  info "Reverse proxy inside the cluster (terminates TLS):"
  info "  n = NGINX  (module: azure/3-ingress/nginx)"
  info "  k = Kong   (module: azure/3-ingress/kong)"
  PROXY=$(prompt_choice "Reverse proxy" "n" "n|k")
  echo

elif [[ "$TOPOLOGY" == "1" ]]; then
  if [[ -n "$BYO_PCG_CLUSTER" ]]; then
    PCG_CLUSTER_NAME="$BYO_PCG_CLUSTER"
    APPS_CLUSTER_NAME="$BYO_APPS_CLUSTER"
  else
    PCG_CLUSTER_NAME=$(prompt  "Gateway cluster name" "pcg-cluster")
    APPS_CLUSTER_NAME=$(prompt "Apps cluster name"    "apps-cluster")
  fi
  echo

  # VNet name prefix — drives "<prefix>-vnet" / "<prefix>-rg". Only matters when
  # we CREATE the network; with BYO network the resource group is explicit.
  if [[ -z "$SKIP_NETWORK" ]]; then
    VNET_NAME=$(prompt "Shared VNet name prefix (names the VNet and resource group)" "pcg-shared")
    echo
  else
    VNET_NAME="pcg-shared"
  fi
  RG_NAME="${BYO_RG:-${VNET_NAME}-rg}"

  # Gateway hostname — ALWAYS needed (it's the hostname apps use).
  info "Gateway hostname (the FQDN apps will use to reach the gateway — e.g., pcg.internal.newrelic):"
  if [[ -n "$SKIP_DNS_ZONE" ]]; then
    info "  BYO zone: this hostname must be inside '$BYO_DNS_ZONE_NAME'."
  else
    info "  Greenfield: a private zone is created from the hostname's parent domain."
  fi
  # Loop until we get a hostname with at least one dot — a bare name has no
  # parent zone and would only fail minutes later at terraform plan.
  while :; do
    PCG_HOSTNAME=$(prompt "Gateway hostname" "pcg.internal.newrelic")
    if [[ "$PCG_HOSTNAME" != *.* ]]; then
      warn "  Gateway hostname must be a subdomain (e.g. pcg.internal.newrelic)."
      continue
    fi
    if [[ -n "$SKIP_DNS_ZONE" && "$PCG_HOSTNAME" != *".${BYO_DNS_ZONE_NAME}" ]]; then
      warn "  '$PCG_HOSTNAME' is not inside your zone '$BYO_DNS_ZONE_NAME' — module 5 would reject it."
      continue
    fi
    break
  done
  if [[ -n "$SKIP_DNS_ZONE" ]]; then
    ZONE_NAME="$BYO_DNS_ZONE_NAME"
  else
    ZONE_NAME=$(echo "$PCG_HOSTNAME" | cut -d. -f2-)
    info "  Zone name derived: $ZONE_NAME"
  fi
  echo

  info "Optional: add an in-cluster NGINX/Kong proxy BETWEEN Application Gateway and the gateway"
  info "  n = No     (direct Application Gateway → gateway, simplest, the tested path)"
  info "  N = NGINX  layered (Application Gateway → NGINX in cluster → gateway)"
  info "  K = Kong   layered (Application Gateway → Kong  in cluster → gateway)"
  LAYERED=$(prompt_choice "Layered proxy" "n" "n|N|K")
  echo

  info "Optional: OTLP gRPC (4317) through an internal Azure load balancer"
  info "  Application Gateway cannot carry gRPC, so gRPC senders need their own path."
  warn "  The gRPC path is PLAINTEXT inside the VNet (the api-key header is unencrypted there)."
  if confirm "Create the internal gRPC load balancer?"; then
    GRPC_LB="y"
    GRPC_HOSTNAME=$(prompt "gRPC hostname (must be inside the private DNS zone)" "pcg-grpc.${PCG_HOSTNAME#*.}")
    if [[ "$GRPC_HOSTNAME" != *.* || "${GRPC_HOSTNAME#*.}" != "${PCG_HOSTNAME#*.}" ]]; then
      warn "  '$GRPC_HOSTNAME' is not in the same domain as '$PCG_HOSTNAME' — module 5 would reject it."
      GRPC_HOSTNAME="pcg-grpc.${PCG_HOSTNAME#*.}"
      info "  Using $GRPC_HOSTNAME instead."
    fi
    info "  To place the load balancer in a custom subnet, set grpc_lb_subnet_name in the tfvars after this run."
  fi
  echo
fi

info "Gateway install mode:"
info "  f = Flux mode    — 1 values.yaml; installs Flux (needs cluster-admin)"
info "  x = Fluxless mode — 2 values.yaml files; namespace-scoped, no Flux"
info "      (Fluxless also supports a DaemonSet: daemonset.enabled in the gateway values file)"
PCG_MODE=$(prompt_choice "Gateway install mode" "f" "f|x")
echo

# ─── Step 3b: Terraform state + AKS API server access ────────────────────────
valid_cidr() {
  local c="$1" ip mask x
  [[ "$c" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$ ]] || return 1
  [[ "$c" != "0.0.0.0/0" ]] || return 1
  ip="${c%/*}"; mask="${c#*/}"
  (( 10#$mask <= 32 )) || return 1
  local IFS=.
  for x in $ip; do (( 10#$x <= 255 )) || return 1; done
}

BACKEND_HCL="$REPO_ROOT/azure/backend.hcl"
INIT_FLAGS=""
USE_REMOTE_STATE=""

info "Terraform state: every module keeps its state in an Azure Storage account you"
info "already own (encryption, versioning and soft delete are that account's settings;"
info "locking is automatic). The state holds secrets, so do not use a local file for"
info "anything real. Sign-in is your 'az login'; you need 'Storage Blob Data Contributor'"
info "on the container."
USE_REMOTE_STATE=$(prompt_choice "Use your existing storage account for Terraform state" "y" "y|n")
echo

if [[ "$USE_REMOTE_STATE" == "y" ]]; then
  if should_write_tfvars "azure/backend.hcl"; then
    while :; do
      SA_RG=$(prompt_required "  Resource group of the storage account")
      [[ "$SA_RG" =~ ^[A-Za-z0-9._()-]+$ ]] && break
      warn "  Invalid resource group name."
    done
    while :; do
      SA_NAME=$(prompt_required "  Storage account name")
      [[ "$SA_NAME" =~ ^[a-z0-9]{3,24}$ ]] && break
      warn "  Storage account names are 3-24 lowercase letters and digits."
    done
    while :; do
      SA_CONTAINER=$(prompt "  Container name" "tfstate")
      [[ "$SA_CONTAINER" =~ ^[a-z0-9-]{3,63}$ ]] && break
      warn "  Container names are 3-63 lowercase letters, digits and hyphens."
    done
    cat > azure/backend.hcl <<BACKEND_EOF
# Auto-generated by azure/scripts/deploy.sh. Gitignored. Format: azure/backend.hcl.example
resource_group_name  = "$SA_RG"
storage_account_name = "$SA_NAME"
container_name       = "$SA_CONTAINER"
BACKEND_EOF
    success "Wrote azure/backend.hcl"
  fi
  INIT_FLAGS=" -backend-config=$BACKEND_HCL"
else
  warn "Local state selected: state files (with secrets) stay on this machine, unencrypted, unversioned and unlocked."
  while IFS= read -r d; do
    printf 'terraform {\n  backend "local" {}\n}\n' > "$d/backend_override.tf"
  done < <(grep -rl --include=providers.tf '^  backend "azurerm"' azure | grep -v '/\.terraform/' | xargs -n1 dirname)
  info "  Wrote backend_override.tf (backend \"local\") into each module."
fi
echo

API_MODE=""
API_CIDRS=""
if [[ -z "$SKIP_AKS" ]]; then
  info "AKS API server access (the cluster API must not be open to the whole internet):"
  info "  r = restrict to your admin IP range(s) — public endpoint, only those CIDRs may connect"
  info "  p = private cluster — no public endpoint; Terraform must run from inside or"
  info "      peered with the VNet (VPN, jump host, self-hosted runner)"
  info "  o = open to the internet — NOT recommended"
  API_MODE=$(prompt_choice "API server access" "r" "r|p|o")
  case "$API_MODE" in
    r)
      info "  Include the public IP of the machine that runs Terraform, as a /32"
      info "  (for example the output of: curl -s https://ifconfig.me)."
      if [[ -n "$SKIP_NETWORK" ]]; then
        warn "  Your own subnet: also add the nodes' egress public IP(s) (NAT gateway / firewall),"
        warn "  or the nodes cannot reach the API server and the cluster fails to create."
      else
        info "  The NAT gateway's IP (the nodes' egress) is added automatically."
      fi
      while :; do
        raw=$(prompt_required "  Allowed CIDR(s), comma separated (e.g. 203.0.113.10/32)")
        API_CIDRS=""; ok="y"
        IFS=',' read -r -a cidrs <<< "$raw"
        for c in "${cidrs[@]}"; do
          c="${c// /}"
          if valid_cidr "$c"; then
            API_CIDRS="${API_CIDRS:+$API_CIDRS, }\"$c\""
          else
            warn "  Not a valid CIDR (0.0.0.0/0 is rejected): $c"; ok=""
          fi
        done
        [[ -n "$ok" ]] && break
      done
      API_CIDRS="[$API_CIDRS]"
      ;;
    p) warn "  Private cluster: 'terraform apply' and kubectl only work from a network that can reach the VNet." ;;
    o) warn "  The API server will be reachable from the whole internet (allow_unrestricted_api_server = true)." ;;
  esac
  echo
fi

# ─── Step 4: write tfvars ────────────────────────────────────────────────────
tf_list_zones() {
  if [[ -n "$USE_ZONES" ]]; then echo '["1", "2", "3"]'; else echo '[]'; fi
}

# node_pool block for a cluster: $1 = node count
build_node_pool() {
  local count="$1"
  if [[ "$SIZING" == "t" ]]; then
    cat <<EOF
node_pool = {
  vm_size             = "Standard_D2s_v5"
  os_disk_size_gb     = 30
  enable_auto_scaling = false
  node_count          = $count
  min_count           = $count
  max_count           = $count
}
EOF
  else
    echo "# node_pool: module default (production sizing)"
  fi
}

build_values_files() {
  echo "# ── Gateway values files (download PROD values from the New Relic wizard) ──────"
  if [[ "$PCG_MODE" == "x" ]]; then
    echo 'agent_control_values_file = "./agent-control-values.yaml"'
  fi
  echo 'pcg_values_file           = "./pcg-values.yaml"'
  echo
}

# AKS API server restriction ($API_MODE chosen in Step 3b); nothing for BYO AKS.
build_api_access() {
  [[ -n "$SKIP_AKS" ]] && return 0
  case "$API_MODE" in
    r) printf '# ── AKS API server: only these CIDRs may reach it ─────────────────────────────\napi_server_authorized_ip_ranges = %s\n' "$API_CIDRS" ;;
    p) printf '# ── AKS API server: private cluster (no public endpoint) ───────────────────────\nprivate_cluster_enabled = true\n' ;;
    o) printf '# ── AKS API server: OPEN to the internet (not recommended) ────────────────────\nallow_unrestricted_api_server = true\n' ;;
  esac
}

build_intra_tfvars() {
  cat <<EOF
# Auto-generated by azure/scripts/deploy.sh — edit before re-running terraform apply.

# ── Core ─────────────────────────────────────────────────────────────────────
cluster_name        = "$CLUSTER_NAME"
location            = "$LOCATION"
availability_zones  = $(tf_list_zones)
tags = {
  Purpose  = "pipeline-control-gateway"
  Topology = "intra-cluster"
}

EOF

  if [[ -n "$SKIP_NETWORK" || -n "$SKIP_AKS" ]]; then
    cat <<EOF
# ── BYO network / AKS (skipping azure/1-network and/or azure/2-aks) ───────────
resource_group_name = "$BYO_RG"
EOF
    if [[ -n "$BYO_VNET_ID" ]]; then
      cat <<EOF
# Your existing VNet. Intra-cluster modules find the cluster by name and don't
# read this; it is recorded here so the file describes what you brought (modules
# that don't declare it just print a harmless "undeclared variable" warning).
vnet_id             = "$BYO_VNET_ID"
EOF
    fi
    [[ -n "$BYO_NODE_SUBNET_PCG" ]] && echo "node_subnet_id      = \"$BYO_NODE_SUBNET_PCG\""
    echo
  else
    cat <<EOF
vnet_cidr           = "10.0.0.0/16"
create_appgw_subnet = false

EOF
  fi

  if [[ -z "$SKIP_AKS" ]]; then
    build_node_pool 3
    echo
    build_api_access
    echo
  fi

  if [[ -n "$SKIP_CERT_MANAGER_INSTALLER" ]]; then
    cat <<EOF
# ── BYO cert-manager (skipping 4.1-installer and 4.2-cluster-issuer) ─────────
issuer_name                   = "$BYO_ISSUER_NAME"
ca_secret_name                = "$BYO_CA_SECRET_NAME"
ca_public_configmap_name      = "$BYO_CA_CONFIGMAP_NAME"
ca_public_configmap_namespace = "$BYO_CA_CONFIGMAP_NAMESPACE"

EOF
  fi

  if [[ -n "$SKIP_PCG_CERTIFICATE" ]]; then
    cat <<EOF
# ── BYO gateway TLS Secret (skipping 4.3-pcg-certificate) ────────────────────
tls_secret_name = "$BYO_TLS_SECRET_NAME"

EOF
  fi

  if [[ "$PROXY" == "k" ]]; then
    cat <<EOF
# ── Kong terminates TLS using the Secret from 4.3 (or your BYO Secret) ───────
proxy_tls_enabled = true

EOF
  else
    cat <<EOF
# ── NGINX terminates TLS using the Secret from 4.3 (or your BYO Secret) ──────
nginx_tls_enabled = true

EOF
  fi
  build_values_files
}

build_pcg_tfvars() {
  cat <<EOF
# Auto-generated by azure/scripts/deploy.sh — edit before re-running terraform apply.
# Out-of-cluster, gateway-side cluster. Pair file: out-of-cluster-apps.tfvars.

# ── Core ─────────────────────────────────────────────────────────────────────
cluster_name       = "$PCG_CLUSTER_NAME"
vnet_name          = "$VNET_NAME"
location           = "$LOCATION"
availability_zones = $(tf_list_zones)
tags = {
  Purpose  = "pipeline-control-gateway"
  Topology = "out-of-cluster"
  Cluster  = "$PCG_CLUSTER_NAME"
}

# Two-cluster modules (4.2-out-of-cluster-tls) read these.
pcg_cluster_name  = "$PCG_CLUSTER_NAME"
apps_cluster_name = "$APPS_CLUSTER_NAME"

EOF

  if [[ -n "$SKIP_NETWORK" || -n "$SKIP_AKS" ]]; then
    cat <<EOF
# ── BYO network / AKS ────────────────────────────────────────────────────────
resource_group_name      = "$BYO_RG"
# 4.2-out-of-cluster-tls reads these two instead of resource_group_name
pcg_resource_group_name  = "$BYO_RG"
apps_resource_group_name = "$BYO_RG"
EOF
    [[ -n "$BYO_NODE_SUBNET_PCG" ]] && echo "node_subnet_id           = \"$BYO_NODE_SUBNET_PCG\""
    echo
  fi

  if [[ -z "$SKIP_NETWORK" ]]; then
    cat <<EOF
# ── Network (azure/1-network creates it) ─────────────────────────────────────
vnet_cidr           = "10.0.0.0/16"
node_subnet_names   = ["$PCG_CLUSTER_NAME", "$APPS_CLUSTER_NAME"]
create_appgw_subnet = true

EOF
  fi

  if [[ -z "$SKIP_AKS" ]]; then
    build_node_pool 3
    echo
    build_api_access
    echo
  fi

  if [[ -n "$SKIP_AGIC" ]]; then
    cat <<EOF
# ── BYO ingress controller (skipping azure/3-ingress/agic) ───────────────────
ingress_class_name = "$BYO_INGRESS_CLASS"
appgw_private_ip   = "$BYO_INGRESS_IP"   # DNS A-record target
# ingress_annotations = { "your.controller/annotation" = "value" }

EOF
  else
    if [[ -n "$BYO_APPGW_SUBNET_ID" ]]; then
      cat <<EOF
# ── BYO Application Gateway subnet ───────────────────────────────────────────
appgw_subnet_id = "$BYO_APPGW_SUBNET_ID"

EOF
    fi
    cat <<EOF
# ── Application Gateway frontend (must fall inside the AppGW subnet) ─────────
appgw_private_ip = "10.0.0.10"

EOF
  fi

  if [[ -n "$SKIP_NETWORK" ]]; then
    cat <<EOF
# ── Your existing VNet (4.1-private-dns-zone links the DNS zone to it) ───────
vnet_id = "$BYO_VNET_ID"

EOF
  fi

  if [[ -n "$SKIP_DNS_ZONE" ]]; then
    cat <<EOF
# ── BYO Private DNS zone (skipping 4.1-private-dns-zone) ─────────────────────
private_dns_zone_name                = "$BYO_DNS_ZONE_NAME"
private_dns_zone_resource_group_name = "$BYO_DNS_ZONE_RG"

EOF
  else
    cat <<EOF
# ── Private DNS zone (4.1 creates it; module 5 writes the A-record into it) ──
private_dns_zone_name                = "$ZONE_NAME"
private_dns_zone_resource_group_name = ""   # empty = the shared resource group

EOF
  fi

  if [[ "$LAYERED" == "N" ]]; then
    cat <<EOF
# ── layered: Application Gateway → NGINX → gateway ───────────────────────────
pcg_service_name     = "pcg-nginx"
pcg_otlp_http_port   = 80
pcg_nr_receiver_port = 80

EOF
  elif [[ "$LAYERED" == "K" ]]; then
    cat <<EOF
# ── layered: Application Gateway → Kong → gateway ────────────────────────────
# Kong chart 2.38.0 with proxy.tls.enabled=false exposes proxy.http.servicePort=80.
# If a chart upgrade changes that default, update these.
pcg_service_name     = "pcg-kong-kong-proxy"
pcg_otlp_http_port   = 80
pcg_nr_receiver_port = 80

EOF
  fi

  cat <<EOF
# ── AGIC/ingress + DNS record on gateway install (5-pcg/*) ───────────────────
create_agic_ingress       = true
create_private_dns_record = true
pcg_hostname              = "$PCG_HOSTNAME"
pcg_agic_tls_secret_name  = "pcg-agic-tls-secret"   # created by 4.3-pcg-certificate (cert-manager) or 4.2-out-of-cluster-tls (your CA)

EOF
  if [[ -n "$GRPC_LB" ]]; then
    cat <<EOF
# ── OTLP gRPC through an internal load balancer (5-pcg/*): PLAINTEXT, VNet-internal ──
create_grpc_internal_lb  = true
grpc_hostname            = "$GRPC_HOSTNAME"      # must sit inside the private DNS zone
grpc_lb_subnet_name      = ""                    # empty = the pcg cluster's node subnet
grpc_target_service_name = "pipeline-control-gateway"   # keep, even with a layered proxy

EOF
  fi
  if [[ -n "$BYO_CA" ]]; then
    cat <<EOF
# ── TLS: your own CA signs the gateway cert (4.2-out-of-cluster-tls) ─────────
# The CA key and server key are stored in Terraform state: use encrypted remote state.
ca_source = "terraform"

EOF
  else
    cat <<EOF
# ── TLS: cert-manager owns the CA and the gateway cert (the default; no private ──
# keys in Terraform state). 4.3-pcg-certificate reads these; its Secret is what AGIC
# reads, and its SANs must include the hostname apps use.
secret_name     = "pcg-agic-tls-secret"
pcg_subdomain   = "${PCG_HOSTNAME%%.*}"
internal_domain = "${PCG_HOSTNAME#*.}"

EOF
  fi
  build_values_files
}

build_apps_tfvars() {
  cat <<EOF
# Auto-generated by azure/scripts/deploy.sh — edit before re-running terraform apply.
# Out-of-cluster, apps (sender) cluster. Only 2-aks reads this file.

cluster_name       = "$APPS_CLUSTER_NAME"
vnet_name          = "$VNET_NAME"
location           = "$LOCATION"
availability_zones = $(tf_list_zones)
tags = {
  Purpose  = "pipeline-control-gateway"
  Topology = "out-of-cluster"
  Cluster  = "$APPS_CLUSTER_NAME"
}

EOF
  if [[ -n "$SKIP_NETWORK" || -n "$SKIP_AKS" ]]; then
    echo "resource_group_name = \"$BYO_RG\""
    [[ -n "$BYO_NODE_SUBNET_APPS" ]] && echo "node_subnet_id      = \"$BYO_NODE_SUBNET_APPS\""
    echo
  else
    echo "node_subnet_names = [\"$PCG_CLUSTER_NAME\", \"$APPS_CLUSTER_NAME\"]   # same as the gateway file"
    echo
  fi
  if [[ -z "$SKIP_AKS" ]]; then
    build_node_pool 2
    echo
    build_api_access
  fi
}

if [[ "$TOPOLOGY" == "2" ]]; then
  VARFILE_INTRA="azure/intra-cluster.tfvars"
  if should_write_tfvars "$VARFILE_INTRA"; then
    info "Writing $VARFILE_INTRA..."
    build_intra_tfvars > "$VARFILE_INTRA"
    success "Created $VARFILE_INTRA"
  fi

elif [[ "$TOPOLOGY" == "1" ]]; then
  VARFILE_PCG="azure/out-of-cluster-pcg.tfvars"
  VARFILE_APPS="azure/out-of-cluster-apps.tfvars"

  if should_write_tfvars "$VARFILE_PCG"; then
    info "Writing $VARFILE_PCG..."
    build_pcg_tfvars > "$VARFILE_PCG"
    success "Created $VARFILE_PCG"
  fi

  if should_write_tfvars "$VARFILE_APPS"; then
    info "Writing $VARFILE_APPS..."
    build_apps_tfvars > "$VARFILE_APPS"
    success "Created $VARFILE_APPS"
  fi
fi

# ─── Step 5: print apply sequence ────────────────────────────────────────────
echo
info "==================================================================="
info "  APPLY SEQUENCE — copy-paste one command at a time from repo root"
info "==================================================================="
info "Verify each plan before typing 'yes'."
info "The gateway install (Step 5) MUST come before the NGINX/Kong proxy (Step 6)"
info "— the proxy resolves the gateway upstream at startup, so the gateway must exist first."
echo

step() {
  local skip_flag="$1" step_num="$2" description="$3" cmd="$4"
  printf "  # Step %s: %s\n" "$step_num" "$description"
  if [[ -n "$skip_flag" ]]; then
    printf "  # SKIPPED (BYO in tfvars).\n\n"
  else
    printf "  %s\n\n" "$cmd"
  fi
}

# print_gateway_step <tfvars path relative to the module (../../X)>
print_gateway_step() {
  local varfile="$1"
  echo "  # Step 5: gateway install"
  echo "  #   Get PROD values.yaml from New Relic UI → Pipeline Control → Setup wizard first."
  echo "  #   Re-download if they are more than a few hours old: expired credentials make"
  echo "  #   agent-control fail with 'Client authentication failed: Expired clien…'."
  if [[ "$PCG_MODE" == "f" ]]; then
    cat <<EOF
  cp /path/to/values-newrelic-gateway.yaml azure/5-pcg/flux/pcg-values.yaml
  (cd azure/5-pcg/flux && terraform init${INIT_FLAGS} && terraform apply -var-file=$varfile)

EOF
  else
    cat <<EOF
  cp /path/to/agent-control-deployment-values.yaml   azure/5-pcg/fluxless/agent-control-values.yaml
  cp /path/to/pipeline-control-gateway-values.yaml   azure/5-pcg/fluxless/pcg-values.yaml
  #   For a DaemonSet instead of a Deployment, add to pcg-values.yaml (and lower
  #   resources on small nodes):  daemonset: { enabled: true }
  (cd azure/5-pcg/fluxless && terraform init${INIT_FLAGS} && terraform apply -var-file=$varfile)

EOF
  fi
}

if [[ "$TOPOLOGY" == "2" ]]; then
  echo "  # ═══ intra-cluster apply — run from repo root ══════════════════════════════════════"
  echo

  step "$SKIP_NETWORK" "1" "VNet + subnets" \
    "(cd azure/1-network && terraform init${INIT_FLAGS} && terraform apply -var-file=../intra-cluster.tfvars)"

  step "$SKIP_AKS" "2" "AKS cluster + node pool" \
    "(cd azure/2-aks && terraform init${INIT_FLAGS} && terraform apply -var-file=../intra-cluster.tfvars)"

  echo "  # Credentials (kubectl context is named after the cluster)"
  echo "  az aks get-credentials -g $RG_NAME -n $CLUSTER_NAME --overwrite-existing"
  echo "  kubectl config use-context $CLUSTER_NAME"
  echo

  step "$SKIP_CERT_MANAGER_INSTALLER" "3" "cert-manager (Helm chart + CRDs)" \
    "(cd azure/4-dns-tls/cert-manager/4.1-installer && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../intra-cluster.tfvars)"

  step "$SKIP_CERT_MANAGER_INSTALLER" "4a" "Internal CA + ClusterIssuer" \
    "(cd azure/4-dns-tls/cert-manager/4.2-cluster-issuer && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../intra-cluster.tfvars)"

  step "$SKIP_PCG_CERTIFICATE" "4b" "Gateway TLS cert + CA bundle Secret" \
    "(cd azure/4-dns-tls/cert-manager/4.3-pcg-certificate && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../intra-cluster.tfvars)"

  print_gateway_step "../../intra-cluster.tfvars"

  if [[ "$PROXY" == "n" ]]; then
    echo "  # Step 6: NGINX reverse proxy (terminates TLS, fronts the gateway)"
    echo "  (cd azure/3-ingress/nginx && terraform init${INIT_FLAGS} && terraform apply -var-file=../../intra-cluster.tfvars)"
    echo
    echo "  #   If NGINX returns 504 later (e.g. after switching Flux <-> Fluxless):"
    echo "  #     kubectl -n newrelic rollout restart deploy/pcg-nginx"
  else
    echo "  # Step 6: Kong reverse proxy (terminates TLS, fronts the gateway)"
    echo "  (cd azure/3-ingress/kong && terraform init${INIT_FLAGS} && terraform apply -var-file=../../intra-cluster.tfvars)"
    echo
    echo "  #   If Kong returns 503/504 later (e.g. after switching Flux <-> Fluxless):"
    echo "  #     kubectl -n newrelic rollout restart deploy/pcg-kong-kong"
  fi
  echo

elif [[ "$TOPOLOGY" == "1" ]]; then
  echo "  # ═══ out-of-cluster (private DNS) apply — run from repo root ═══════════════"
  echo "  # Two tfvars files. 2-aks runs TWICE via Terraform workspaces (one per cluster)."
  echo

  step "$SKIP_NETWORK" "1" "Shared VNet + node subnets + Application Gateway subnet (once)" \
    "(cd azure/1-network && terraform init${INIT_FLAGS} && terraform apply -var-file=../out-of-cluster-pcg.tfvars)"

  if [[ -n "$SKIP_AKS" ]]; then
    printf "  # Step 2: AKS (BOTH clusters)\n  # SKIPPED (BYO in tfvars).\n\n"
  else
    cat <<EOF
  # Step 2: AKS (BOTH clusters) — one workspace per cluster
  cd azure/2-aks
  terraform init${INIT_FLAGS}
  terraform workspace new pcg-cluster  2>/dev/null || terraform workspace select pcg-cluster
  terraform apply -var-file=../out-of-cluster-pcg.tfvars
  terraform workspace new apps-cluster 2>/dev/null || terraform workspace select apps-cluster
  terraform apply -var-file=../out-of-cluster-apps.tfvars
  terraform workspace select default
  cd -

EOF
  fi

  cat <<EOF
  # Credentials for both clusters (contexts are named after the clusters)
  az aks get-credentials -g $RG_NAME -n $PCG_CLUSTER_NAME  --overwrite-existing
  az aks get-credentials -g $RG_NAME -n $APPS_CLUSTER_NAME --overwrite-existing
  kubectl --context $PCG_CLUSTER_NAME  get nodes
  kubectl --context $APPS_CLUSTER_NAME get nodes

EOF

  step "$SKIP_AGIC" "3" "Application Gateway + AGIC (installed on the gateway cluster, ~10 min)" \
    "(cd azure/3-ingress/agic && terraform init${INIT_FLAGS} && terraform apply -var-file=../../out-of-cluster-pcg.tfvars)"

  step "$SKIP_DNS_ZONE" "4a" "Private DNS zone (linked to the VNet)" \
    "(cd azure/4-dns-tls/private/4.1-private-dns-zone && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars)"

  if [[ -n "$BYO_CA" ]]; then
    cat <<EOF
  # Step 4b: Out-of-cluster TLS (BYO CA — your CA signs the gateway cert)
  (cd azure/4-dns-tls/private/4.2-out-of-cluster-tls && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars \\
      -var="ca_cert_pem=\$(cat $BYO_CA_CERT_FILE)" -var="ca_private_key_pem=\$(cat $BYO_CA_KEY_FILE)")

EOF
  else
    cat <<EOF
  # Step 4b: cert-manager CA + gateway certificate (the default: no private keys in Terraform state)
  #   4.1 installs cert-manager and trust-manager; 4.2 creates the CA and publishes its PUBLIC cert
  #   as a ConfigMap; 4.3 issues the gateway cert into the gateway cluster (Secret pcg-agic-tls-secret).
  (cd azure/4-dns-tls/cert-manager/4.1-installer && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars)
  (cd azure/4-dns-tls/cert-manager/4.2-cluster-issuer && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars)
  (cd azure/4-dns-tls/cert-manager/4.3-pcg-certificate && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars)

  # Step 4c: copy ONLY the CA's public cert to the apps cluster (pcg-ca-bundle)
  (cd azure/4-dns-tls/private/4.2-out-of-cluster-tls && terraform init${INIT_FLAGS} && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars)

EOF
  fi

  cat <<EOF
  # Verify the Secrets landed (no tfvars copy-back needed on Azure — the
  # Application Gateway IP is known at apply time, unlike AWS's ALB hostname):
  kubectl --context $PCG_CLUSTER_NAME  -n newrelic get secret pcg-agic-tls-secret
  kubectl --context $APPS_CLUSTER_NAME -n default  get secret pcg-ca-bundle

EOF

  print_gateway_step "../../out-of-cluster-pcg.tfvars"

  if [[ -n "$GRPC_LB" ]]; then
    cat <<EOF
  # OTLP gRPC: senders in the apps cluster use $GRPC_HOSTNAME:4317 (plaintext, no TLS).
  #   Outputs: terraform output grpc_endpoint / grpc_internal_lb_ip (from 5-pcg).
  #   Teardown needs nothing extra: the load balancer is removed with 5-pcg.

EOF
  fi

  if [[ "$LAYERED" == "N" ]]; then
    cat <<EOF
  # Step 6: Layered NGINX proxy (Application Gateway → NGINX → gateway)
  #   The Ingress in Step 5 already targets pcg-nginx (pcg_service_name in tfvars).
  #   AGIC reconciles on its own once the Service appears (~30-60s) — no re-apply
  #   of Step 5. Verify:  kubectl --context pcg-cluster -n newrelic get endpoints pcg-nginx
  (cd azure/3-ingress/nginx && terraform init${INIT_FLAGS} && terraform apply -var-file=../../out-of-cluster-pcg.tfvars -var="nginx_tls_enabled=false")

EOF
  elif [[ "$LAYERED" == "K" ]]; then
    cat <<EOF
  # Step 6: Layered Kong proxy (Application Gateway → Kong → gateway)
  #   The Ingress in Step 5 already targets pcg-kong-kong-proxy (pcg_service_name in
  #   tfvars). AGIC reconciles on its own once the Service appears (~30-60s) — no
  #   re-apply of Step 5. Verify:
  #     kubectl --context pcg-cluster -n newrelic get endpoints pcg-kong-kong-proxy
  (cd azure/3-ingress/kong && terraform init${INIT_FLAGS} && terraform apply -var-file=../../out-of-cluster-pcg.tfvars -var="proxy_tls_enabled=false")

EOF
  fi
fi

# ── Post-apply hints ─────────────────────────────────────────────────────────
PCG_DIR="flux"; [[ "$PCG_MODE" == "x" ]] && PCG_DIR="fluxless"
info "==================================================================="
info "  AFTER APPLY — verify"
info "==================================================================="
if [[ "$TOPOLOGY" == "2" ]]; then
  info "  kubectl get pods -n newrelic"
  info "  # Send test OTLP logs through the in-cluster path:"
  info "  export NR_LICENSE_KEY=\$(awk '/^[[:space:]]*licenseKey:/ {print \$2}' azure/5-pcg/${PCG_DIR}/pcg-values.yaml | tr -d '\"')"
  if [[ "$PROXY" == "k" ]]; then
    # The test script defaults to the NGINX Service name; point it at Kong's.
    info "  PCG_HOSTNAME=pcg-kong-kong-proxy.newrelic.svc.cluster.local \\"
    info "    azure/tests/send-inventory-logs-intra-cluster.sh        # expect 4 x HTTP 200"
  else
    info "  azure/tests/send-inventory-logs-intra-cluster.sh        # expect 4 x HTTP 200"
  fi
elif [[ "$TOPOLOGY" == "1" ]]; then
  info "  # Send test OTLP logs through the out-of-cluster path:"
  info "  export NR_LICENSE_KEY=\$(awk '/^[[:space:]]*licenseKey:/ {print \$2}' azure/5-pcg/${PCG_DIR}/pcg-values.yaml | tr -d '\"')"
  info "  export CTX_APPS=$APPS_CLUSTER_NAME"
  info "  azure/tests/send-inventory-logs-out-of-cluster.sh       # expect 4 x HTTP 200"
  info "  # APM agent test: azure/tests/sample-app-apm-nodejs-out-of-cluster.yaml"
fi
info "  # Confirm delivery in New Relic with the testID the script prints:"
info "  #   FROM Log SELECT * WHERE testID = '<id>' SINCE 30 minutes ago"
echo
info "See azure/README.md for the full walkthrough + troubleshooting."
info "For teardown: azure/scripts/teardown.sh"
