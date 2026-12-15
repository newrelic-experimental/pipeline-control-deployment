#!/usr/bin/env bash
# Copy cert-manager's root CA (cert + key) from the gateway cluster into Key Vault.
# The key travels cluster -> az CLI -> vault directly; it never touches Terraform.
#
# Usage: backup-root-ca.sh --cluster NAME --resource-group RG --vault VAULT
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

az aks get-credentials --name "$CLUSTER" --resource-group "$RG" --file "$WORK/kubeconfig" --overwrite-existing >/dev/null
KC=(kubectl --kubeconfig "$WORK/kubeconfig" -n "$NS")

CRT="$("${KC[@]}" get secret "$K8S_SECRET" -o 'jsonpath={.data.tls\.crt}' | base64 -d)"
KEY="$("${KC[@]}" get secret "$K8S_SECRET" -o 'jsonpath={.data.tls\.key}' | base64 -d)"
[ -n "$CRT" ] && [ -n "$KEY" ] || { echo "secret $NS/$K8S_SECRET is missing tls.crt or tls.key" >&2; exit 1; }

printf '%s\n' "$CRT" | openssl x509 -noout -text | grep -q 'CA:TRUE' \
  || { echo "tls.crt is not a CA certificate; refusing to back it up" >&2; exit 1; }
# The key must match the certificate.
[ "$(printf '%s\n' "$CRT" | openssl x509 -noout -pubkey)" = "$(printf '%s\n' "$KEY" | openssl pkey -pubout)" ] \
  || { echo "tls.key does not match tls.crt" >&2; exit 1; }

printf '%s\n%s\n' "$CRT" "$KEY" > "$WORK/root-ca.pem"

az keyvault secret set --vault-name "$VAULT" --name "$SECRET_NAME" \
  --file "$WORK/root-ca.pem" --encoding utf-8 --content-type application/x-pem-file \
  --query '{name:name, version:id, expires:attributes.expires}' -o json

echo "Backed up $NS/$K8S_SECRET to Key Vault $VAULT as '$SECRET_NAME'." >&2
