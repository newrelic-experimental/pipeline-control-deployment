# 3-ingress/kong

Kong as the in-cluster reverse proxy, an **alternative** to [`3-ingress/nginx`](../nginx/). Mirrors [`aws/3-ingress/reverse-proxy-within-cluster/kong`](../../../aws/3-ingress/reverse-proxy-within-cluster/kong/). Kong, its CRDs and the Ingress routing are pure Kubernetes, so the only Azure-specific parts are the cluster lookup and provider wiring (`cluster_name` + `resource_group_name`, same as the NGINX module).

Use it two ways:

| Mode | Topology | `proxy_tls_enabled` | Who terminates TLS |
|---|---|---|---|
| **Intra-cluster** | apps in the gateway's cluster | `true` (default) | Kong, with the Secret from `4.3-pcg-certificate` |
| **Layered** | out-of-cluster, Kong between Application Gateway and the gateway | `false` | Application Gateway; Kong speaks plain HTTP on port 80 |

Mutually exclusive with `3-ingress/nginx` for the same role: apply one, not both.

> **Status:** applied and tested on a live AKS cluster in **intra-cluster mode** (`proxy_tls_enabled = true`): HTTPS logs through Kong return 200, and OTLP gRPC through Kong on 443 (TLS) is accepted by the gateway.

## Why Kong instead of NGINX?

- Your organisation already standardises on Kong.
- You want Kong plugins (auth, rate limiting, request transformation) in front of the gateway.
- You want the same proxy choice as the AWS reference architecture.

Otherwise use [`3-ingress/nginx`](../nginx/).

## What it creates

- CRDs for Kong, applied from the vendored `kong-crds.yaml` (see [About the vendored CRDs](#about-the-vendored-crds)).
- A Kong Helm release in the `newrelic` namespace: DB-less, ClusterIP, no load balancer.
- Two `Ingress` resources on `IngressClass=kong`:
  - **HTTP/HTTPS**: `/v1/traces|metrics|logs` to the gateway's OTLP HTTP port 4318; `/metric/v1`, `/v1/accounts/events`, `/agent_listener` and `/` to the NR-proprietary receiver on port 80.
  - **gRPC** (`konghq.com/protocols: grpc,grpcs`): to a dedicated Service `pcg-grpc-upstream` (see [Why a separate gRPC Service](#why-a-separate-grpc-service)), which forwards to the gateway's OTLP gRPC port 4317.
- A small ClusterIP Service `pcg-grpc-upstream`, selecting the same pods as the gateway's Service and annotated `konghq.com/protocol: grpc`.

## Apply order

Apply the **gateway first** (module 5), then Kong. Kong resolves its upstream at startup, so the gateway Service must already exist. If you ever switch between Flux and Fluxless and Kong returns 503/504, restart it: `kubectl -n newrelic rollout restart deploy/pcg-kong-kong`.

## Usage: intra-cluster

```bash
# prerequisites: 1-network, 2-aks, 4.1, 4.2, 4.3 and 5-pcg already applied
cd azure/3-ingress/kong
terraform init
terraform apply -var-file=../../intra-cluster.tfvars
```

`intra-cluster.tfvars` needs no Kong-specific values unless you change defaults. Do **not** set `nginx_tls_enabled`; it belongs to the NGINX module.

Apps reach the gateway at **`pcg-kong-kong-proxy.newrelic.svc.cluster.local`** (the Kong chart names its proxy Service `<release_name>-kong-proxy`; default release `pcg-kong`). The certificate from `4.3-pcg-certificate` already includes that name (its `kong_service_name` defaults to `pcg-kong-kong-proxy`). If you change `release_name`, change `kong_service_name` in 4.3 too, or TLS verification fails with a name mismatch.

## Usage: layered out-of-cluster

Kong sits between Application Gateway (AGIC) and the gateway: `sender → Application Gateway (TLS) → Kong (HTTP :80) → gateway`.

1. In `out-of-cluster-pcg.tfvars`, point the AGIC Ingress at Kong instead of the gateway:

   ```hcl
   pcg_service_name     = "pcg-kong-kong-proxy"
   pcg_otlp_http_port   = 80
   pcg_nr_receiver_port = 80
   ```

2. Apply `5-pcg` as usual, then Kong with TLS off:

   ```bash
   cd azure/3-ingress/kong
   terraform init
   terraform apply -var-file=../../out-of-cluster-pcg.tfvars -var="proxy_tls_enabled=false"
   ```

The Ingress from step 1 already targets Kong, so AGIC picks it up on its own once the Service exists (about a minute). Check with `kubectl --context pcg-cluster -n newrelic get endpoints pcg-kong-kong-proxy`.

Notes:
- Kong's Ingress rules match on **host**. The shared tfvars `pcg_hostname = "pcg.internal.newrelic"` is passed to this module as well, so Kong should match the Host header Application Gateway forwards. AGIC doesn't rewrite the Host unless you set its `backend-hostname` annotation; confirm this on the first run.
- Kong chart 2.38.0 with `proxy.tls.enabled=false` exposes the proxy on **port 80**. If a chart upgrade changes that, update the two port variables above.
- gRPC (4317) is not routed through Application Gateway in the current design, so the layered path carries HTTP traffic only.

## BYO: reuse an existing Kong

Skip this module. Nothing downstream consumes its outputs. Create Ingress resources against your Kong with `ingressClassName: kong`, routing the paths in [Routing](#routing) to Service `pipeline-control-gateway` in `newrelic`.

| Requirement | Detail |
|---|---|
| Kong Ingress Controller 2.9+ | Older versions may not recognise the annotations |
| Kong CRDs installed | `KongIngress`, `KongPlugin`, and so on |
| IngressClass `kong` registered | `kubectl get ingressclass` |
| Proxy Service reachable in-cluster | Apps hit it directly |
| Certificate covering the proxy Service DNS name | From `4.3-pcg-certificate` or your own PKI (see its [BYO](../../4-dns-tls/cert-manager/4.3-pcg-certificate/README.md#byo-reuse-an-existing-tls-cert-for-the-gateway) section; skipping 4.3 also skips `pcg-ca-bundle`) |

For the **layered** case with your own Kong, skip this module and set `pcg_service_name` and the two ports in `out-of-cluster-pcg.tfvars` to your Kong proxy Service (HTTP port).

## Routing

Matches `3-ingress/nginx`.

| Path / protocol | Backend port | Purpose |
|---|---|---|
| `/v1/traces`, `/v1/metrics`, `/v1/logs` | gateway 4318 | OTLP HTTP |
| `/metric/v1`, `/v1/accounts/events`, `/agent_listener` | gateway 80 | NR proprietary agent traffic |
| `/` (catch-all) | gateway 80 | NR proprietary default |
| gRPC (`grpc`, `grpcs`) | gateway 4317 | OTLP gRPC |

## Prerequisites

- `1-network`, `2-aks`, the cert-manager modules (intra-cluster) or `3-ingress/agic` and `4-dns-tls/private` (layered), and `5-pcg` applied.
- Intra-cluster only: the TLS Secret from `4.3` (`pcg-tls-secret` by default) exists in `newrelic`.
- The gateway Service `pipeline-control-gateway` exists in `newrelic`.
- `3-ingress/nginx` is **not** applied in the same role (both would claim the same Secret and paths).

## Verify

```bash
# Kong pods Running
kubectl --context <cluster> -n newrelic get pods -l app.kubernetes.io/name=kong
# proxy Service and Ingresses
kubectl --context <cluster> -n newrelic get svc pcg-kong-kong-proxy
kubectl --context <cluster> -n newrelic get ingress

# intra-cluster end to end (the test script defaults to the NGINX name, so override it)
export NR_LICENSE_KEY=$(awk '/^[[:space:]]*licenseKey:/ {print $2}' ../../5-pcg/flux/pcg-values.yaml | tr -d '"')
PCG_HOSTNAME=pcg-kong-kong-proxy.newrelic.svc.cluster.local ../../tests/send-inventory-logs-intra-cluster.sh   # expect 4 x HTTP 200
```

For the layered path, run `tests/send-inventory-logs-out-of-cluster.sh` as usual.

## Inputs

| Name | Description | Default |
|---|---|---|
| `cluster_name` | AKS cluster name | `pcg-cluster` |
| `vnet_name` | Naming prefix from module 1 (only resolves the resource group default) | `""` |
| `resource_group_name` | Resource group of the cluster (set it for BYO) | `""` (`<name>-rg`) |
| `namespace` | Namespace to install Kong into | `newrelic` |
| `release_name` | Helm release name | `pcg-kong` |
| `kong_chart_version` | Kong Helm chart version | `2.38.0` |
| `kong_image_tag` | Kong image tag | `3.7` |
| `replicas` | Kong proxy replicas | `2` |
| `proxy_tls_enabled` | Kong serves TLS on 443 (`true`) or plain HTTP behind Application Gateway (`false`) | `true` |
| `tls_secret_name` | TLS Secret to terminate with | `pcg-tls-secret` |
| `pcg_hostname` | Hostname apps use (Kong proxy Service DNS name by default) | `pcg-kong-kong-proxy.newrelic.svc.cluster.local` |
| `pcg_namespace` | Namespace of the gateway | `newrelic` |
| `pcg_upstream_service_name` | Service Kong's own Ingress routes to (the gateway) | `pipeline-control-gateway` |
| `pcg_upstream_otlp_http_port` / `_otlp_grpc_port` / `_nr_receiver_port` | Gateway ports Kong routes to | 4318 / 4317 / 80 |
| `pcg_grpc_service_name` | Name of the dedicated gRPC Service this module creates | `pcg-grpc-upstream` |

The `pcg_upstream_*` names are deliberate. In `5-pcg/*`, `pcg_service_name` and the port variables describe what **Application Gateway** routes to (Kong itself, in layered mode). Reusing the same name with the opposite meaning caused a routing bug in the AWS equivalent.

## Outputs

`namespace`, `release_name`, `ingress_class`, `proxy_service_name`, `pcg_hostname`, `pcg_https_url`, `pcg_grpc_endpoint`, and `agent_config_example` (ready-to-paste env vars for app pods).

## Why a separate gRPC Service

Kong chooses the protocol it speaks to a backend **per Service** (the `konghq.com/protocol` annotation), not per port. The gateway chart's Service carries HTTP (80, 4318) and gRPC (4317) together. Without the annotation Kong forwards to port 4317 over HTTP/1.x, and the gateway resets the connection (the client sees `stream terminated by RST_STREAM with error code: INTERNAL_ERROR`; Kong logs `upstream sent no valid HTTP/1.0 header`). Annotating the chart's Service would push the HTTP routes onto gRPC too, and Helm owns that Service. So this module creates its own Service for gRPC and copies the selector from the gateway's Service, which keeps it correct in both Deployment and DaemonSet install modes.

It must live in the gateway's namespace (a Service only selects pods in its own namespace); a precondition fails the plan with guidance if `namespace` and `pcg_namespace` differ.

## Known limitations

- **`release_name` and certificate coverage are coupled** (see the note under intra-cluster usage).
- **gRPC** is routed on 443 with `grpcs` in intra-cluster mode only. Non-OTLP gRPC clients need their own Ingress rule.
- **Layered mode** carries HTTP only.

## About the vendored CRDs

`kong-crds.yaml` (about 3,000 lines) is copied from the Kong chart repo at the tag matching `kong_chart_version`, and applied directly with `kubernetes_manifest`, outside Helm. Kong's chart installs CRDs through a pre-install hook that does not set Helm ownership labels, so Helm's post-install check rejects them and the first apply fails with `invalid ownership metadata ... missing key "app.kubernetes.io/managed-by"`. Applying the CRDs ourselves and running the chart with `installCRDs=false` avoids that. A separate CRD-only Helm release hits the same problem, so that doesn't work either.

When bumping `kong_chart_version`, refresh the file from the matching tag:

```bash
curl -sf "https://raw.githubusercontent.com/Kong/charts/kong-<NEW_VERSION>/charts/kong/crds/custom-resource-definitions.yaml" \
  -o azure/3-ingress/kong/kong-crds.yaml
```

## Troubleshooting

- **Kong pods `CrashLoopBackOff` with a cert mount error:** the TLS Secret is missing or malformed. `kubectl -n newrelic get secret pcg-tls-secret`.
- **503/504 from Kong:** the gateway Service did not exist when Kong started, or you switched Flux/Fluxless. Restart Kong (see Apply order).
- **Config not picked up:** `kubectl -n newrelic logs -l app.kubernetes.io/name=kong -c ingress-controller`.
- **`x509: certificate is not valid for any names`:** the hostname you use isn't in the certificate. Use `pcg-kong-kong-proxy.newrelic.svc.cluster.local`, or match `kong_service_name` in 4.3 if you changed `release_name`.
- **Layered mode returns 404 from Kong:** the Host header didn't match. Make sure `pcg_hostname` passed to this module equals the hostname senders use.
- **gRPC resets:** the TLS certificate must cover the hostname, and the client must send SNI.

## Destroy

```bash
terraform destroy -var-file=../../intra-cluster.tfvars
# layered: terraform destroy -var-file=../../out-of-cluster-pcg.tfvars -var="proxy_tls_enabled=false"
```

Removes the Helm release, the Ingresses and the CRDs. Destroy it **before** `5-pcg`.
