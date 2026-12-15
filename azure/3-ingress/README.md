# 3-ingress/ — Ingress options

Ingress choices split by role. Pick based on your topology:

## `agic/` — Application Gateway (the out-of-cluster pattern)

Builds an Azure Application Gateway v2 and installs AGIC (Application Gateway Ingress Controller), which programs the gateway's listeners and rules from `Ingress` objects. Traffic path: **sender (another cluster, VM, peered VNet) → private DNS → Application Gateway private IP → gateway pod**.

Used when telemetry reaches the gateway from outside the cluster the gateway runs in. The gateway is internal only: a static private frontend IP carries all real traffic.

> Structurally the reverse of AWS: Terraform builds the Application Gateway, and AGIC only configures it. AWS's controller creates the ALB itself.

## `nginx/` and `kong/` — intra-cluster reverse proxy

In-cluster reverse proxy that terminates TLS and forwards to the gateway. Traffic path: **app pod → NGINX/Kong pod → gateway pod (all in the same cluster)**.

Used when the workloads sending telemetry run in the same cluster as the gateway.

Pick one:
- **`nginx/`**: static NGINX Deployment, hand-configured
- **`kong/`**: Kong Ingress Controller, dynamic

Either can also be layered **behind** `agic/` in the out-of-cluster topology. See [Out-of-cluster optional: with an in-cluster reverse proxy](../README.md#out-of-cluster-optional-with-an-in-cluster-reverse-proxy-in-the-middle).

## Why the split

`agic/` provisions an Azure resource outside the cluster; `nginx/` and `kong/` live inside the cluster and provision nothing in Azure. If you're picking by category name alone: **Azure load balancer → `agic/`. In-cluster proxy → `nginx/` or `kong/`.**

## Apply order notes

- `agic/` goes **before** `5-pcg` (the Ingress that AGIC watches is created by `5-pcg`).
- `nginx/` and `kong/` go **after** `5-pcg` (NGINX resolves the gateway Service at startup and crash-loops with `host not found in upstream` otherwise).
