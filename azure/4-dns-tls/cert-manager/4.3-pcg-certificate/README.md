# 4.3-pcg-certificate/

Issues the actual certificate the gateway/NGINX presents to agents, and exports the internal CA's public half as a `pcg-ca-bundle` Secret for agents to trust. Azure equivalent of [`aws/4-dns-tls/cert-manager/4.3-pcg-certificate`](../../../../aws/4-dns-tls/cert-manager/4.3-pcg-certificate/) — effectively identical, since the `Certificate` resource and SAN list are pure cert-manager/Kubernetes.

## This is the certificate real TLS handshakes actually see

Unlike `4.2-cluster-issuer`'s internal CA certificate (never transmitted live), **this** certificate is the one NGINX presents during every real connection — which is why its SAN list has to cover every hostname an agent might actually type: the gateway's own Service DNS names, NGINX's Service DNS names, and (for parity with the AWS repo) Kong's, even though no Azure Kong module exists yet.

## This closes the loop for `azure/3-ingress/nginx`'s KNOWN GAP

That module defaults `nginx_tls_enabled = true`, so it needs the Secret this module creates. Once this module is applied:

1. `nginx_tls_enabled = true` is already the default; `azure/intra-cluster.tfvars` also sets it explicitly.
2. Confirm `tls_secret_name` (NGINX's variable, default `pcg-tls-secret`) matches this module's `secret_name` output — they share the same default, so no change needed unless you overrode one of them.

## The CA bundle never reads the root's private key

`pcg-ca-bundle` is built from the root CA's **public** certificate only. It is read from the ConfigMap `ca_public_configmap_namespace/ca_public_configmap_name` (default `cert-manager/pcg-ca-public`, key `ca.crt`) with a native `kubernetes_config_map_v1` data source. That ConfigMap is written by the trust-manager `Bundle` in `4.2-cluster-issuer`, which copies only `tls.crt`. A `kubernetes_secret_v1` data source on the CA Secret would instead load `tls.key` into Terraform state. Nothing is executed during `apply`.

With your own CA, create a ConfigMap of the same shape (key `ca.crt`, public cert only) and point `ca_public_configmap_name` / `ca_public_configmap_namespace` at it.

## Use with the out-of-cluster topology

When the apps run in a second cluster, this module issues the gateway's certificate and `4.2-out-of-cluster-tls` (with `ca_source = "cert-manager"`) copies only the root's public cert to the apps cluster. Two settings must line up:

- `secret_name = "pcg-agic-tls-secret"` — the Secret the AGIC Ingress in module 5 reads (`pcg_agic_tls_secret_name`). This module's default (`pcg-tls-secret`) is for the intra-cluster NGINX setup.
- The certificate's SANs must include the hostname apps use. The default `pcg.internal.newrelic` (`pcg_subdomain` + `internal_domain`) matches `pcg_hostname` in `4.2-out-of-cluster-tls`.

## Apply order

Must run **after** `4.2-cluster-issuer` (needs `internal-ca-issuer` to exist) and **before** `azure/3-ingress/nginx` is switched to `nginx_tls_enabled = true` (needs `pcg-tls-secret` to exist, or NGINX crash-loops trying to mount a Secret that isn't there).

## BYO: reuse an existing TLS cert for the gateway

Skip this module if you already have a certificate. Create the Secret yourself in the gateway namespace and point NGINX at it:

```bash
kubectl -n newrelic create secret tls my-gateway-tls --cert=tls.crt --key=tls.key
```

```hcl
# 3-ingress/nginx
nginx_tls_enabled = true
tls_secret_name   = "my-gateway-tls"
```

| Requirement | Detail |
|---|---|
| Secret type `kubernetes.io/tls` with keys `tls.crt` and `tls.key` | What NGINX mounts |
| In namespace `newrelic` | Same namespace as NGINX and the gateway |
| SANs cover the names senders use, for example `pcg-nginx.newrelic.svc.cluster.local` | TLS verification |

**Skipping this module also skips `pcg-ca-bundle`.** That Secret holds the CA senders use to verify the gateway, and this module is what normally creates it (keys `ca.crt` and `pcg-ca.pem`, both the CA certificate). With BYO, create it from your own CA:

```bash
kubectl -n newrelic create secret generic pcg-ca-bundle \
  --from-file=ca.crt=my-ca.pem --from-file=pcg-ca.pem=my-ca.pem
```

You must create the `newrelic` namespace yourself before the Secret. `5-pcg` does not create it by default (`create_pcg_namespace = false`), so there is nothing to change there.

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. Key outputs consumed downstream:

- `secret_name` — must match `azure/3-ingress/nginx`'s `tls_secret_name`
- `ca_bundle_secret_name` — what agent pods would mount as their CA trust source
