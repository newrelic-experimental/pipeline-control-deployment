#!/usr/bin/env bash
#
# Pipeline Control gateway (Azure) — Guided Teardown (scaffold)
#
# Interactive helper that prints the sequence of `terraform destroy` commands
# needed to tear down your gateway infrastructure. Mirror-image of deploy.sh
# (and of aws/scripts/teardown.sh).
#
# Prints commands only — does NOT run terraform destroy for you. You copy-paste
# the printed commands in order.
#
# Handles both topologies:
#   - intra-cluster — 1 tfvars file
#   - out-of-cluster (private DNS) — 2 tfvars files + workspaces
#
# What this scaffold does NOT do:
#   - Actually execute terraform destroy (you copy-paste the commands)
#   - Delete your tfvars files (leaves them alone — your call)
#   - Delete your state files (leaves them alone)
#   - Clean up orphan Azure resources — detect only, cleanup manual
#
# BYO: modules you skipped on install were never applied, so their
# `terraform destroy` has nothing in state and is a no-op. Skip those lines if
# you prefer — your own VNet/AKS/zone is never touched either way.
#
# Usage:
#   ./azure/scripts/teardown.sh

set -euo pipefail

# ── styling ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { printf "%bℹ%b  %s\n" "$BLUE"   "$NC" "$*"; }
success() { printf "%b✓%b %s\n"  "$GREEN"  "$NC" "$*"; }
warn()    { printf "%b⚠%b %s\n"  "$YELLOW" "$NC" "$*"; }
die()     { printf "%b✗%b %s\n"  "$RED"    "$NC" "$*" >&2; exit 1; }
danger()  { printf "%b⚠  %s%b\n" "$RED"    "$*"  "$NC"; }

# ── locate repo root (script lives at azure/scripts/, so ../..) ──────────────
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

# ── loud opening banner ──────────────────────────────────────────────────────
echo
danger "================================================================"
danger "  PIPELINE CONTROL GATEWAY GUIDED TEARDOWN (AZURE)"
danger "  This will produce a destroy plan for your gateway infrastructure."
danger "  Destroy is IRREVERSIBLE. Read every command before pasting it."
danger "================================================================"
echo

# ── prompt helpers ───────────────────────────────────────────────────────────
prompt() {
  local label="$1" default="$2" var prompt_str
  prompt_str=$(printf "%b%s%b [%s]: " "$BLUE" "$label" "$NC" "$default")
  read -r -p "$prompt_str" var
  echo "${var:-$default}"
}

prompt_choice() {
  # prompt_choice "label" "default" "opt1|opt2|opt3"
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

# ── prompt: which topology ───────────────────────────────────────────────────
info "Which topology did you deploy?"
info "  1 = out-of-cluster (private DNS + private CA)"
info "      — azure/out-of-cluster-{pcg,apps}.tfvars, two AKS clusters"
info "  2 = intra-cluster — azure/intra-cluster.tfvars, one AKS cluster"
TOPOLOGY=$(prompt_choice "Topology (1 or 2)" "2" "1|2")
echo

# ── prompt: which reverse proxy ──────────────────────────────────────────────
PROXY=""
if [[ "$TOPOLOGY" == "2" ]]; then
  info "Which reverse proxy did you apply?"
  info "  n = NGINX  (module: azure/3-ingress/nginx)"
  info "  k = Kong   (module: azure/3-ingress/kong)"
  PROXY=$(prompt_choice "Reverse proxy" "n" "n|k")
else
  info "Did you use a layered in-cluster proxy (Application Gateway → NGINX/Kong → gateway)?"
  info "  n = No (direct Application Gateway → gateway)"
  info "  N = NGINX layered"
  info "  K = Kong layered"
  PROXY=$(prompt_choice "Layered proxy" "n" "n|N|K")
fi
echo

# ── prompt: which gateway install mode ───────────────────────────────────────
info "Which gateway install mode did you apply?"
info "  f = Flux mode     (module: azure/5-pcg/flux)"
info "  x = Fluxless mode (module: azure/5-pcg/fluxless)"
PCG_MODE=$(prompt_choice "Gateway install mode" "f" "f|x")
echo

# ── cluster names (used in the kubectl cleanup lines) ────────────────────────
if [[ "$TOPOLOGY" == "2" ]]; then
  CLUSTER_NAME=$(prompt "AKS cluster name" "pcg-cluster")
else
  PCG_CLUSTER_NAME=$(prompt  "Gateway cluster name" "pcg-cluster")
  APPS_CLUSTER_NAME=$(prompt "Apps cluster name"    "apps-cluster")
fi
echo

# ── heads-ups ────────────────────────────────────────────────────────────────
warn "State-drift heads-up: if any 'terraform apply' was interrupted, Helm releases"
warn "may exist without Terraform state tracking them. 'terraform destroy' will NOT"
warn "remove releases it doesn't know about."
info "After destroy, verify with:  helm list -n newrelic"
info "If any releases remain:"
info "  helm uninstall newrelic-pcg              -n newrelic"
info "  helm uninstall agent-control-deployment  -n newrelic"
info "  helm uninstall agent-control-bootstrap   -n newrelic-agent-control"
echo

if [[ "$PCG_MODE" == "f" ]]; then
  warn "Flux mode: destroy 5-pcg FIRST, while the cluster and Flux controllers still exist."
  warn "If a namespace sticks in Terminating (Flux finalizers), clear them:"
  info "  for kind in helmreleases.helm.toolkit.fluxcd.io helmrepositories.source.toolkit.fluxcd.io helmcharts.source.toolkit.fluxcd.io; do"
  info "    for ns in newrelic newrelic-agent-control; do"
  info "      kubectl -n \$ns get \$kind -o name 2>/dev/null | xargs -r -I{} kubectl -n \$ns patch {} --type=merge -p '{\"metadata\":{\"finalizers\":null}}'"
  info "    done"
  info "  done"
  echo
fi

if [[ "$TOPOLOGY" == "1" ]]; then
  warn "Out-of-cluster notes:"
  warn "  - 4.2 and 5-pcg write to the clusters, so destroy them BEFORE 2-aks."
  warn "  - The Application Gateway takes several minutes to delete."
  warn "  - 2-aks uses one workspace per cluster: check 'terraform workspace show' before"
  warn "    EACH destroy — destroying with the wrong tfvars/workspace pair hits the wrong cluster."
  echo
fi

echo
danger "================================================================"
danger "  DESTROY SEQUENCE — copy-paste one command at a time"
danger "  Verify each plan shows only destroys before typing 'yes'"
danger "  (Each terraform destroy is itself interactive, so nothing is destroyed"
danger "   by pasting a command — you still confirm at every destroy.)"
danger "================================================================"
echo

# print_gateway_destroy <tfvars path relative to the module>
print_gateway_destroy() {
  local varfile="$1"
  if [[ "$PCG_MODE" == "f" ]]; then
    echo "  (cd azure/5-pcg/flux && terraform destroy -var-file=$varfile)"
  else
    echo "  (cd azure/5-pcg/fluxless && terraform destroy -var-file=$varfile)"
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# Intra-cluster destroy sequence
# ─────────────────────────────────────────────────────────────────────────────
if [[ "$TOPOLOGY" == "2" ]]; then
  cat <<'EOF'

  # ═══ intra-cluster destroy — reverse of apply order ══════════════════════════════════
  # All commands start from repo root. tfvars: azure/intra-cluster.tfvars.

  # ── Step 6: reverse proxy (destroy FIRST — reverse of apply order) ──────────
EOF
  if [[ "$PROXY" == "n" ]]; then
    echo "  (cd azure/3-ingress/nginx && terraform destroy -var-file=../../intra-cluster.tfvars)"
  else
    echo "  (cd azure/3-ingress/kong && terraform destroy -var-file=../../intra-cluster.tfvars)"
  fi
  echo
  echo "  # ── Step 5: gateway install (removes Helm releases + Deployment/Service) ────"
  print_gateway_destroy "../../intra-cluster.tfvars"

  cat <<EOF

  # ── Step 4b: gateway certificate + CA bundle Secret ────────────────────────
  (cd azure/4-dns-tls/cert-manager/4.3-pcg-certificate && terraform destroy -var-file=../../../intra-cluster.tfvars)

  # ── Step 4a: internal CA + ClusterIssuer ───────────────────────────────────
  (cd azure/4-dns-tls/cert-manager/4.2-cluster-issuer && terraform destroy -var-file=../../../intra-cluster.tfvars)

  # ── Step 3: cert-manager Helm release + CRDs ───────────────────────────────
  (cd azure/4-dns-tls/cert-manager/4.1-installer && terraform destroy -var-file=../../../intra-cluster.tfvars)

  # ── Step 2: AKS cluster ────────────────────────────────────────────────────
  (cd azure/2-aks && terraform destroy -var-file=../intra-cluster.tfvars)

  # ── Step 1: VNet + subnets ─────────────────────────────────────────────────
  (cd azure/1-network && terraform destroy -var-file=../intra-cluster.tfvars)

  # ── Local cleanup: stale kube context ──────────────────────────────────────
  kubectl config delete-context $CLUSTER_NAME

EOF

# ─────────────────────────────────────────────────────────────────────────────
# Out-of-cluster destroy sequence
# ─────────────────────────────────────────────────────────────────────────────
elif [[ "$TOPOLOGY" == "1" ]]; then
  cat <<EOF

  # ═══ out-of-cluster (private DNS) destroy — reverse of apply order ═════════
  # All commands start from repo root.
  # tfvars: azure/out-of-cluster-{pcg,apps}.tfvars

  # ── Step 0: test workloads in the apps cluster ─────────────────────────────
  kubectl --context $APPS_CLUSTER_NAME delete -f azure/tests/sample-app-apm-nodejs-out-of-cluster.yaml --ignore-not-found
  kubectl --context $APPS_CLUSTER_NAME -n default delete secret pcg-connectivity-nodejs-license --ignore-not-found
  kubectl --context $APPS_CLUSTER_NAME delete pod pcg-test --ignore-not-found

EOF
  if [[ "$PROXY" == "N" ]]; then
    cat <<'EOF'
  # ── Step 6: layered NGINX proxy (destroy FIRST — reverse of apply) ─────────
  (cd azure/3-ingress/nginx && terraform destroy -var-file=../../out-of-cluster-pcg.tfvars -var="nginx_tls_enabled=false")

EOF
  elif [[ "$PROXY" == "K" ]]; then
    cat <<'EOF'
  # ── Step 6: layered Kong proxy (destroy FIRST — reverse of apply) ──────────
  (cd azure/3-ingress/kong && terraform destroy -var-file=../../out-of-cluster-pcg.tfvars -var="proxy_tls_enabled=false")

EOF
  fi
  echo "  # ── Step 5: gateway install (removes the Ingress + Private DNS A-record) ────"
  print_gateway_destroy "../../out-of-cluster-pcg.tfvars"

  cat <<EOF

  # ── Step 4b: out-of-cluster TLS (Secrets in BOTH clusters — clusters must still exist) ─
  (cd azure/4-dns-tls/private/4.2-out-of-cluster-tls && terraform destroy -var-file=../../../out-of-cluster-pcg.tfvars)

  # ── Step 4b': cert-manager (skip if you used your own CA) — AFTER the TLS module above ─
  #   The TLS module reads the CA's public cert at plan time, so it must go first.
  #   Reverse of apply: certificate, then issuer (+ trust-manager Bundle), then the installer.
  #   If 4.3 hangs on the 'newrelic' namespace, see the destroy notes in
  #   azure/4-dns-tls/private/4.2-out-of-cluster-tls/README.md.
  (cd azure/4-dns-tls/cert-manager/4.3-pcg-certificate && terraform destroy -var-file=../../../out-of-cluster-pcg.tfvars)
  (cd azure/4-dns-tls/cert-manager/4.2-cluster-issuer && terraform destroy -var-file=../../../out-of-cluster-pcg.tfvars)
  (cd azure/4-dns-tls/cert-manager/4.1-installer && terraform destroy -var-file=../../../out-of-cluster-pcg.tfvars)

  # ── Step 4a: Private DNS zone ──────────────────────────────────────────────
  (cd azure/4-dns-tls/private/4.1-private-dns-zone && terraform destroy -var-file=../../../out-of-cluster-pcg.tfvars)

  # ── Step 3: Application Gateway + AGIC (several minutes) ───────────────────
  (cd azure/3-ingress/agic && terraform destroy -var-file=../../out-of-cluster-pcg.tfvars)

  # ── Step 2: AKS — destroy BOTH workspaces (apps-cluster first, then pcg-cluster) ─
  cd azure/2-aks
  terraform workspace select apps-cluster
  terraform destroy -var-file=../out-of-cluster-apps.tfvars
  terraform workspace select pcg-cluster
  terraform destroy -var-file=../out-of-cluster-pcg.tfvars
  terraform workspace select default
  terraform workspace delete apps-cluster
  terraform workspace delete pcg-cluster
  cd -

  # ── Step 1: Shared VNet ────────────────────────────────────────────────────
  (cd azure/1-network && terraform destroy -var-file=../out-of-cluster-pcg.tfvars)

  # ── Local cleanup: stale kube contexts ─────────────────────────────────────
  kubectl config delete-context $PCG_CLUSTER_NAME
  kubectl config delete-context $APPS_CLUSTER_NAME

EOF
fi

# ── Post-destroy checks ──────────────────────────────────────────────────────
cat <<'EOF'
  # ═══ Post-destroy checks (paste after all destroys complete) ═══════════════

  # 1. Resource groups: the project RG and the MC_* node resource groups should be gone
  #    (skip any group you brought yourself):
  az group list -o table

  # 2. Orphans AKS/Application Gateway can leave behind:
  az network application-gateway list -o table
  az network public-ip list --query "[?ipConfiguration==null].[name,resourceGroup]" -o table
  az network nic list --query "[?virtualMachine==null && privateEndpoint==null].[name,resourceGroup]" -o table
  az network private-dns zone list -o table

  # 3. Orphan Helm releases (state can lose these on interrupted applies) — only
  #    meaningful if the cluster still exists:
  helm list -n newrelic
  helm list -n newrelic-agent-control 2>/dev/null || true

EOF

info "Done. Paste the commands above one at a time, verifying each plan output."
info "See azure/README.md for the full walkthrough + troubleshooting."
