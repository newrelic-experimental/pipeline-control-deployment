# 4-dns-tls/ — DNS + TLS options

DNS and TLS bundled by variant. Pick ONE subdirectory based on your topology:

## `cert-manager/` — the intra-cluster pattern (also usable out-of-cluster)

In-cluster CA machinery. No external DNS involved. Apps reach the gateway via Kubernetes Service DNS names.
- **`4.1-installer/`**: cert-manager Helm install + CRDs
- **`4.2-cluster-issuer/`**: self-signed issuer, internal root CA, CA `ClusterIssuer`
- **`4.3-pcg-certificate/`**: requests the gateway's certificate and publishes the CA bundle as a Secret
- **`4.4-root-ca-backup/`**: optional Key Vault backup of the root CA

Apply order: `4.1` → `4.2` → `4.3` (→ `4.4` optional).

## `private/` — out-of-cluster

Private DNS + private CA. Senders resolve the gateway's hostname through a VNet-linked Azure Private DNS zone and trust a private CA.
- **`4.1-private-dns-zone/`**: private DNS zone linked to the shared VNet
- **`4.2-out-of-cluster-tls/`**: CA + server cert + Secret distribution to both clusters

Apply order: `4.1` → `4.2`.

No cloud CA service is involved, so there is **no ongoing CA cost** (unlike AWS Private CA). The CA and server keys live in Terraform state in the default mode; see [Secrets in Terraform state](../README.md#secrets-in-terraform-state).

## Out-of-cluster with cert-manager (`ca_source = "cert-manager"`)

The out-of-cluster topology can use cert-manager for the CA so no private key is ever in Terraform state and the leaf auto-renews. Apply `cert-manager/4.1` → `4.2` → `4.3` on the gateway cluster, then `private/4.1`, then `private/4.2-out-of-cluster-tls` with `ca_source = "cert-manager"` (it only copies the root's public cert to the apps cluster). Details in [`private/4.2-out-of-cluster-tls`](private/4.2-out-of-cluster-tls/README.md).

## Which variant to pick

- Intra-cluster deployment → `cert-manager/`
- Out-of-cluster (default) → `cert-manager/` + `private/` with `ca_source = "cert-manager"` (no keys in state, auto-renewal)
- Out-of-cluster, Terraform-generated or BYO CA → `private/` with `ca_source = "terraform"` (keys in state)
- Public DNS is not supported here.

## How the CA's public cert is read

`cert-manager/4.1-installer` also installs trust-manager, and `4.2-cluster-issuer` creates a trust-manager `Bundle` that copies only the root CA's public certificate (`tls.crt`) into the ConfigMap `cert-manager/pcg-ca-public`. `private/4.2` and `cert-manager/4.3` read that ConfigMap with a native `kubernetes_config_map_v1` data source. No shell script runs during `apply`, and the CA private key never reaches Terraform state.
