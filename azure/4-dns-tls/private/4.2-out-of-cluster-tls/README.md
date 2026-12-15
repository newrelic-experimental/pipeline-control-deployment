# 4.2-out-of-cluster-tls

Issues the gateway's TLS certificate for the **out-of-cluster** topology and distributes it to both clusters. Azure equivalent of [`aws/4-dns-tls/private/4.2-out-of-cluster-tls`](../../../../aws/4-dns-tls/private/4.2-out-of-cluster-tls/).

## Apply order

After `4.1-private-dns-zone` and after both clusters exist (`2-aks` applied twice); before `5-pcg`.

```bash
terraform init
terraform apply -var-file=../../../out-of-cluster-pcg.tfvars
```

## Two modes: `ca_source`

| `ca_source` | Who owns the CA and server cert | Private keys in Terraform state? | Auto-renewal |
|---|---|---|---|
| `"terraform"` | This module (Terraform `tls` provider, or your BYO CA) | **Yes** (CA and server keys) | No |
| `"cert-manager"` (default) | cert-manager in the pcg cluster (`cert-manager/4.2-cluster-issuer` + `4.3-pcg-certificate`) | **No** | Yes (leaf: 1 year, renewed 30 days early) |

### `ca_source = "cert-manager"`

The CA's private key is created by cert-manager inside the gateway cluster and never leaves it. This module only:

1. Reads the root's **public** certificate from the ConfigMap `cert-manager/pcg-ca-public` (key `ca.crt`), which the trust-manager `Bundle` in `4.2-cluster-issuer` fills from the CA Secret's `tls.crt` only. It uses a native `kubernetes_config_map_v1` data source; no script runs.
2. Writes it as `pcg-ca-bundle` (`ca.crt` and `pcg-ca.pem`) into the **apps** cluster.

It generates no keys and writes no server cert; the gateway's certificate comes from `4.3-pcg-certificate`.

```hcl
ca_source = "cert-manager"   # the default; shown for clarity
```

Apply order: `4.1-installer` → `4.2-cluster-issuer` → `4.3-pcg-certificate` (set `secret_name = "pcg-agic-tls-secret"`) → this module → `5-pcg`.

Trade-offs: the public cert is copied once, so if the root changes (cluster rebuild without the [`4.4-root-ca-backup`](../../cert-manager/4.4-root-ca-backup/README.md), or the 10-year renewal) re-apply this module to refresh the apps cluster. A cluster admin on the gateway cluster can read the root's private key from its Secret.

The rest of this README describes the `ca_source = "terraform"` mode.

## What it does (`ca_source = "terraform"`)

1. Creates a self-signed root CA and a server cert for `pcg_hostname` with Terraform's `tls` provider.
2. Writes the server cert + key (`kubernetes.io/tls`, default name `pcg-agic-tls-secret`) to the **pcg** cluster's `newrelic` namespace. AGIC reads it via the Ingress's `spec.tls[].secretName`.
3. Writes the CA bundle only (`Opaque`, keys `ca.crt` and `pcg-ca.pem`, default name `pcg-ca-bundle`) to the **apps** cluster's `apps_namespace`, so apps can trust the gateway.

## Differences from AWS

- **No Private CA service and no ongoing cost.** AWS uses ACM-PCA (flat monthly fee); here the CA is just Terraform state.
- **No import step.** ALB needs the cert in ACM; AGIC reads a Kubernetes Secret directly.
- **Not cert-manager.** It lives in one cluster and cannot write Secrets into the other.

## Security note

The CA and server private keys are stored in Terraform state. Use a protected remote backend outside testing.

## Verification (once applied)

```bash
kubectl --context pcg-cluster  -n newrelic get secret pcg-agic-tls-secret -o jsonpath='{.data.tls\.crt}' | base64 -d > /tmp/server.crt
kubectl --context apps-cluster -n default  get secret pcg-ca-bundle       -o jsonpath='{.data.ca\.crt}'  | base64 -d > /tmp/ca.crt
openssl verify -CAfile /tmp/ca.crt /tmp/server.crt
# /tmp/server.crt: OK
```

In `ca_source = "cert-manager"` mode there is no `pcg-agic-tls-secret` from this module; the leaf Secret comes from `4.3-pcg-certificate` (same name if you set `secret_name`).

## Rotation and renewal

- **Terraform mode:** certificates are generated once and not renewed. Re-apply before expiry (`cert_validity_days` default 397, `ca_validity_years` default 10). Rotating the CA or server cert recreates the TLS Secret, which causes about a minute of outage while AGIC picks it up.
- **Any CA change:** restart sender applications. For example the Node APM agent only reads its CA at startup.
- **cert-manager mode:** the leaf renews automatically. After a **root** rotation, destroying `4.3` leaves the old leaf Secret behind and cert-manager adopts it; force a renewal with `cmctl renew` for the Certificate.

## Cleanup

```bash
terraform destroy -var-file=../../../out-of-cluster-pcg.tfvars
```

In `ca_source = "cert-manager"` mode destroy this module **before** destroying cert-manager (`cert-manager/4.1` to `4.3`). The ConfigMap data source reads the CA at plan time, so with the CA gone the destroy plan fails. Workaround if that already happened: `terraform destroy -refresh=false ...`.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `openssl verify` fails | Wrong CA in `pcg-ca-bundle`, or the server cert was re-issued without re-applying | Re-apply this module; confirm both Secrets come from the same apply |
| `x509: certificate signed by unknown authority` from a sender | Sender does not trust `pcg-ca-bundle`, or started before the CA changed | Mount the bundle and restart the sender |
| Plan fails reading the CA on destroy | cert-manager already destroyed | `-refresh=false`; next time destroy this module first |
| `ca_cert_pem`/`ca_private_key_pem` precondition error | Only one of the two was set | Set both, or leave both empty to generate a CA |

## Outputs

`ca_certificate_pem`, `pcg_hostname`, `pcg_tls_secret_ref`, `apps_ca_bundle_secret_ref`.

## BYO: reuse your own CA or certificates

**Your own CA (apply this module):** supply a CA certificate and key and the server cert is signed by it, instead of a generated CA (for example from corporate PKI):

```hcl
ca_cert_pem        = file("corp-ca.crt")      # include intermediates for a chain
ca_private_key_pem = file("corp-ca.key")      # sensitive; stored in Terraform state
```

Set both or neither (a precondition enforces it). The CA certificate you provide is what gets published to the apps cluster, so senders trust it.

**Your own certificates (skip this module):** create both Secrets yourself, then apply module 5:

```bash
# gateway cluster: server cert for pcg_hostname
kubectl --context <pcg> -n newrelic create secret tls pcg-agic-tls-secret --cert=server.crt --key=server.key
# apps cluster: CA only
kubectl --context <apps> -n default create secret generic pcg-ca-bundle --from-file=ca.crt=ca.crt --from-file=pcg-ca.pem=ca.crt
```

| Requirement | Detail |
|---|---|
| Server cert SAN includes `pcg_hostname` | TLS verification by senders |
| Secret names match `pcg_agic_tls_secret_name` (module 5) | Default `pcg-agic-tls-secret` |
| `server.crt` includes any intermediates | AGIC serves what the Secret holds |
