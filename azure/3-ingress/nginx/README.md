# 3-ingress/nginx/ (intra-cluster path)

Deploys a custom NGINX proxy in front of the gateway, inside the same AKS cluster — the Azure equivalent of [`aws/3-ingress/reverse-proxy-within-cluster/nginx`](../../../aws/3-ingress/reverse-proxy-within-cluster/nginx/). No Application Gateway, no AGIC, no dedicated subnet — this is pure Kubernetes, and genuinely cloud-agnostic underneath.

## Why this module looks almost identical to the AWS one

Because it basically is. NGINX's config file doesn't know what cloud it's running on. The only two things that actually differ from the AWS version are:
1. How the module finds the cluster to configure the `kubernetes` provider against (`data "azurerm_kubernetes_cluster"` instead of `data "aws_eks_cluster"`).
2. Resource group / naming resolution, mirroring modules 1 and 2's `cluster_name`/`vnet_name` convention.

## TLS defaults to on

`nginx_tls_enabled` defaults to **`true`**, same as the AWS version. NGINX terminates TLS on port 443 using the Secret `tls_secret_name` (`pcg-tls-secret`), which `4-dns-tls/cert-manager/4.3-pcg-certificate` creates. Apply module 4 first: if the Secret doesn't exist, NGINX crash-loops trying to mount it. Set it to `false` only when something in front of NGINX terminates TLS (see below).

## Ordering requirement — same as AWS

**This module must be applied *after* module 5 (the gateway), not before**, even though it's numbered 3. NGINX's config resolves the gateway's Service DNS name (`pipeline-control-gateway.newrelic.svc.cluster.local`) at container startup — if that Service doesn't exist yet, NGINX crash-loops with `host not found in upstream`. (Module 5 doesn't exist in this repo yet either — apply order will matter once it does.)

## Routing table

| Path | Routed to |
|---|---|
| `/v1/logs`, `/v1/traces`, `/v1/metrics` | OTLP HTTP, port `4318` |
| gRPC (separate listener, port `4317`) | OTLP gRPC |
| `/metric/v1`, `/v1/accounts/events`, `/agent_listener`, `/` (catch-all) | NR-proprietary, port `80` |

Port defaults were verified against the real public `pipeline-control-gateway` Helm chart (pinned `2.5.0`) — the Service exposes NR-proprietary traffic on port `80`, not `8080` (that's only the pod's internal container port).

## Reachable at

`pcg-nginx.newrelic.svc.cluster.local` — standard Kubernetes Service DNS, no custom DNS configuration needed, same as the AWS design.

## BYO: reuse your own ingress / reverse proxy

For the **intra-cluster** pattern you can skip this module and use any ingress you already run:

1. Skip `3-ingress/nginx`.
2. Create an Ingress (or equivalent) pointing at Service `pipeline-control-gateway` in namespace `newrelic`: port `4318` for OTLP HTTP (`/v1/traces`, `/v1/metrics`, `/v1/logs`), `4317` for OTLP gRPC, and `80` for the New Relic proprietary paths (`/metric/v1`, `/v1/accounts/events`, `/agent_listener`, `/`).
3. Your proxy's certificate must cover the DNS name apps use to reach it.

**Prefer Kong?** Use [`3-ingress/kong`](../kong/README.md) instead; the two are mutually exclusive in the same role.

**Layered with a proxy that terminates TLS elsewhere:** keep this module and pass `-var="nginx_tls_enabled=false"` (the default is `true`). Leave it at `true`, with `tls_secret_name` set, for NGINX to terminate TLS itself (the intra-cluster setup). Layered mode (`false`) has been validated but not applied to a cluster.

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. `agent_config_example` output shows exactly what to put in an app's env vars to point it at this proxy.
