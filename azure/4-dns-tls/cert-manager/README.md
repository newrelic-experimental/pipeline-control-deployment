# cert-manager/ — in-cluster TLS

In-cluster CA machinery. cert-manager issues and renews certificates automatically inside the cluster. No external DNS setup needed. Used for the intra-cluster pattern, and optionally for out-of-cluster (see [`../private/4.2-out-of-cluster-tls`](../private/4.2-out-of-cluster-tls/README.md), `ca_source = "cert-manager"`).

## Submodules — apply in order

### `4.1-installer/`
- Installs the cert-manager Helm chart and CRDs

### `4.2-cluster-issuer/`
- Creates a `selfsigned-issuer` (bootstrap), a root CA `Certificate` (secret `internal-ca-secret`, 10 years) and the CA `ClusterIssuer` (`internal-ca-issuer`)
- The `ClusterIssuer` is what signs the gateway's certificate in 4.3

### `4.3-pcg-certificate/`
- Creates the `newrelic` namespace and requests a TLS `Certificate` from the `ClusterIssuer` for the gateway's Service DNS names
- Emits `pcg-tls-secret` (type `kubernetes.io/tls`; set `secret_name = "pcg-agic-tls-secret"` for out-of-cluster) for the ingress module to reference
- Emits `pcg-ca-bundle` (type `Opaque`) for app pods to mount and trust the gateway

### `4.4-root-ca-backup/` (optional)
- Creates an empty Azure Key Vault. Two scripts copy the root CA's key between the cluster and the vault, so the key never touches Terraform state. See its README.

## Apply order

```bash
cd 4.1-installer         && terraform init && terraform apply -var-file=../../../intra-cluster.tfvars
cd ../4.2-cluster-issuer && terraform init && terraform apply -var-file=../../../intra-cluster.tfvars
cd ../4.3-pcg-certificate && terraform init && terraform apply -var-file=../../../intra-cluster.tfvars
```

For out-of-cluster use `../../../out-of-cluster-pcg.tfvars` instead.

## Destroy notes

- Destroy `private/4.2-out-of-cluster-tls` (cert-manager mode) **before** cert-manager.
- Destroying `4.3` leaves the leaf Secret behind. cert-manager adopts a stale leaf after a root rotation: force `cmctl renew` for the Certificate.
- `4.3` owns the `newrelic` namespace. `terraform state rm` it before destroying `4.3` if `5-pcg` or other releases still live there.
- Deleting and recreating the TLS Secret causes about a minute of outage while AGIC picks the new Secret up.

## BYO

If you already have cert-manager with a working issuer:
- Skip `4.1-installer/` (and `4.2-cluster-issuer/` if your issuer exists).
- In `4.3-pcg-certificate/`'s tfvars, set `issuer_name` (and `issuer_kind` for a namespaced `Issuer`).
