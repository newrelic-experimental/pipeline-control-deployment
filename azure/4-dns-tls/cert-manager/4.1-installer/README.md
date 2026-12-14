# 4.1-installer/

Installs cert-manager (Helm chart, which includes the CRDs) and, by default, trust-manager (`install_trust_manager`, chart `trust_manager_version`). trust-manager publishes the root CA's public certificate as a ConfigMap so later modules can read it without a script or the CA private key. Azure equivalent of [`aws/4-dns-tls/cert-manager/4.1-installer`](../../../../aws/4-dns-tls/cert-manager/4.1-installer/) — and essentially identical to it, since cert-manager is pure Helm + CRDs with no cloud-specific behavior at all.

The three custom resources that bootstrap the actual internal CA (`selfsigned-issuer`, the CA `Certificate`, and the real `internal-ca-issuer`) live in the sibling `4.2-cluster-issuer` module, applied **after** this one — `kubernetes_manifest` resolves a resource's schema at plan time, so it can't reference CRDs that don't exist yet. Splitting the Helm install (this module) from the custom-resource creation (4.2) avoids that problem entirely.

## BYO: reuse an existing cert-manager

Skip this module if cert-manager is already installed. Requirements for your installation:

| Requirement | Why |
|---|---|
| cert-manager 1.13 or newer | The Certificate API used by `4.3-pcg-certificate` |
| A `ClusterIssuer` (not a namespaced `Issuer`) | `4.3` references it with `issuer_kind = "ClusterIssuer"` |
| The CA Secret holding `ca.crt` | So the CA can be exported for senders |
| trust-manager in the same namespace as the CA Secret (or your own ConfigMap with the CA's public cert) | `4.3` and `private/4.2` read the CA's public cert from a ConfigMap, not from the Secret |

Then skip `4.2` too (or set `create_internal_ca = false`) and point `4.3-pcg-certificate` at yours:

```hcl
issuer_name         = "my-clusterissuer"
issuer_kind         = "ClusterIssuer"
ca_secret_name           = "my-ca-secret"
ca_public_configmap_name = "my-ca-public"   # ConfigMap with key ca.crt (public cert only)
```

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. `namespace` output is consumed by both sibling modules.
