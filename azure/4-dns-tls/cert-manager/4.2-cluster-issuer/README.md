# 4.2-cluster-issuer/

Bootstraps the internal Certificate Authority: `selfsigned-issuer` → `internal-ca` certificate → `internal-ca-issuer`. Azure equivalent of [`aws/4-dns-tls/cert-manager/4.2-cluster-issuer`](../../../../aws/4-dns-tls/cert-manager/4.2-cluster-issuer/) — effectively identical, since these are pure cert-manager custom resources with zero cloud-specific fields.

## Why three resources instead of one

A Certificate Authority can't sign its own certificate out of nowhere — something has to vouch for it first, even if that something is also made up by you:

1. **`selfsigned-issuer`** — a one-time-use bootstrap issuer. Signs exactly one thing (step 2) and is never used again.
2. **`internal-ca`** — your organization's actual private root certificate, signed by step 1, valid 10 years.
3. **`internal-ca-issuer`** — the real, reusable issuer backed by step 2's certificate. Every future certificate (the gateway's, in `4.3-pcg-certificate`) gets signed by this one, so they all share a common trust anchor — agents only ever need to trust this single CA, not a pile of disconnected self-signed certs.

## Where the root's private key lives

cert-manager generates the root's private key inside the cluster and stores it in the Secret `internal-ca-secret`. Terraform only creates the Certificate object; it never reads or stores the key, so it is not in Terraform state. Anyone who can read Secrets in the `cert-manager` namespace can read it, so restrict that RBAC.

If the cluster is rebuilt, cert-manager makes a new root. To keep the same root, use the optional [`4.4-root-ca-backup`](../4.4-root-ca-backup/README.md) and set `create_root_certificate = false` when restoring (below).

## Public CA ConfigMap (trust-manager Bundle)

This module also creates a trust-manager `Bundle` (`pcg-ca-public`) that copies only the CA Secret's `tls.crt` into a ConfigMap of the same name in the cert-manager namespace. `4.3-pcg-certificate` and `private/4.2-out-of-cluster-tls` read that ConfigMap natively, so no script runs during `apply` and the root CA's private key never reaches Terraform state. Needs trust-manager from `4.1-installer`.

A Bundle can only read a Secret from trust-manager's trust namespace (the cert-manager namespace). If your CA Secret lives elsewhere, set `publish_ca_public_bundle = false` and create the ConfigMap yourself.

trust-manager can read Secrets in that namespace (Kubernetes grants access per Secret, not per key), so it can technically read the CA's private key inside the cluster; it never copies it out.

## Apply order

Must run **after** `4.1-installer` (the CRDs these manifests depend on don't exist until that Helm chart installs them) and **before** `4.3-pcg-certificate` (which needs `internal-ca-issuer` to exist).

## BYO: reuse an existing issuer

Set `create_internal_ca = false`, or skip this module, if you already have a CA issuer. Then in `4.3-pcg-certificate` set `issuer_name`, `issuer_kind` and `ca_secret_name` to your issuer and its CA Secret (and `ca_public_configmap_*` if the CA's public cert is published elsewhere). See [`4.1-installer`](../4.1-installer/README.md#byo-reuse-an-existing-cert-manager) for what that issuer needs.

## Restoring a root from backup (optional)

Set `create_root_certificate = false` to skip `selfsigned-issuer` and the `internal-ca` Certificate. Only `internal-ca-issuer` is created, pointing at an `internal-ca-secret` that you restored first with [`4.4-root-ca-backup/scripts/restore-root-ca.sh`](../4.4-root-ca-backup/README.md). The default (`true`) is unchanged: cert-manager generates the root.

## Inputs / Outputs

See `variables.tf` / `outputs.tf`.
