#!/usr/bin/env bash
# Recreate cert-manager's root CA Secret on a (rebuilt) gateway cluster from Key Vault.
# Run BEFORE applying 4.2-cluster-issuer with create_root_certificate = false, so
# the restored root (and therefore the apps cluster's trust) stays the same.
#
# Usage: restore-root-ca.sh --cluster NAME --resource-group RG --vault VAULT
#          [--secret-name pcg-root-ca] [--namespace cert-manager] [--k8s-secret internal-ca-secret]
set -euo pipefail

CLUSTER="" RG="" VAULT="" SECRET_NAME="pcg-root-ca" NS="cert-manager" K8S_SECRET="internal-ca-secret"
while [ $# -gt 0 ]; do
  case "$1" in
    --cluster) CLUSTER="$2"; shift 2 ;;
    --resource-group) RG="$2"; shift 2 ;;
    --vault) VAULT="$2"; shift 2 ;;
    --secret-name) SECRET_NAME="$2"; shift 2 ;;
    --namespace) NS="$2"; shift 2 ;;
    --k8s-secret) K8S_SECRET="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$CLUSTER" ] && [ -n "$RG" ] && [ -n "$VAULT" ] || { echo "--cluster, --resource-group and --vault are required" >&2; exit 2; }

umask 077
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

az keyvault secret download --vault-name "$VAULT" --name "$SECRET_NAME" --file "$WORK/root-ca.pem" --encoding utf-8
openssl x509 -in "$WORK/root-ca.pem" -out "$WORK/tls.crt"
openssl pkey -in "$WORK/root-ca.pem" -out "$WORK/tls.key"
grep -q 'CA:TRUE' <(openssl x509 -in "$WORK/tls.crt" -noout -text) \
  || { echo "restored certificate is not a CA certificate" >&2; exit 1; }

az aks get-credentials --name "$CLUSTER" --resource-group "$RG" --file "$WORK/kubeconfig" --overwrite-existing >/dev/null
KC=(kubectl --kubeconfig "$WORK/kubeconfig")

"${KC[@]}" get namespace "$NS" >/dev/null 2>&1 || "${KC[@]}" create namespace "$NS"

if "${KC[@]}" -n "$NS" get secret "$K8S_SECRET" >/dev/null 2>&1; then
  echo "secret $NS/$K8S_SECRET already exists; refusing to overwrite it." >&2
  echo "Delete it first if you really want to replace it." >&2
  exit 1
fi

"${KC[@]}" -n "$NS" create secret tls "$K8S_SECRET" --cert "$WORK/tls.crt" --key "$WORK/tls.key"
echo "Restored root CA from Key Vault $VAULT into $NS/$K8S_SECRET." >&2
