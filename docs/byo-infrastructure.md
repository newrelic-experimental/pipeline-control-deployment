# BYO Infrastructure

Almost every module in this repo supports **Bring Your Own** (BYO) infrastructure. If you already have a VPC, an EKS cluster, an ingress controller, cert-manager, a private CA, a Route53 zone — set a few tfvars and skip that module entirely.

This doc is a **map** — the details of each BYO option live in the per-module README, linked below. The pattern is always the same: skip the module's `terraform apply`, set 1–3 variables in your tfvars, run downstream modules normally.

## Skip matrix

| Module | BYO variable(s) in tfvars | Detailed README |
|---|---|---|
| `1-vpc/` | `vpc_id`, `subnet_ids` (or `vpc_name` for tag-based lookup) | [aws/1-vpc/README.md](../aws/1-vpc/README.md#byo--reuse-an-existing-vpc) |
| `2-eks/` | `cluster_name` (data source looks it up fresh) | [aws/2-eks/README.md](../aws/2-eks/README.md#byo--reuse-an-existing-eks-cluster) |
| `3-ingress/alb/` | Nothing — downstream Ingress uses `ingressClassName: alb` | [aws/3-ingress/alb/README.md](../aws/3-ingress/alb/README.md#byo--reuse-an-existing-aws-load-balancer-controller) |
| `3-ingress/reverse-proxy-within-cluster/nginx/` | Nothing (skip entirely, use your own ingress) OR `nginx_tls_enabled = false` for out-of-cluster layered mode | [aws/3-ingress/reverse-proxy-within-cluster/nginx/README.md](../aws/3-ingress/reverse-proxy-within-cluster/nginx/README.md#byo--reuse-your-own-ingress--reverse-proxy) |
| `3-ingress/reverse-proxy-within-cluster/kong/` | Nothing (skip entirely) OR `proxy_tls_enabled = false` for out-of-cluster layered mode | [aws/3-ingress/reverse-proxy-within-cluster/kong/README.md](../aws/3-ingress/reverse-proxy-within-cluster/kong/README.md#byo--reuse-an-existing-kong-installation) |
| `4-dns-tls/cert-manager/4.1-installer/` | `issuer_name`, `ca_secret_name`, `ca_secret_namespace` | [aws/4-dns-tls/cert-manager/4.1-installer/README.md](../aws/4-dns-tls/cert-manager/4.1-installer/README.md#byo--reuse-an-existing-cert-manager) |
| `4-dns-tls/cert-manager/4.3-pcg-certificate/` | `tls_secret_name` | [aws/4-dns-tls/cert-manager/4.3-pcg-certificate/README.md](../aws/4-dns-tls/cert-manager/4.3-pcg-certificate/README.md#byo--reuse-an-existing-tls-cert-for-the-gateway) |
| `4-dns-tls/private/4.1-route53-private-zone/` | Skip entirely; set `route53_zone_id` + `pcg_hostname` in tfvars (consumed by downstream `5-pcg/*` modules) | [aws/4-dns-tls/private/4.1-route53-private-zone/README.md](../aws/4-dns-tls/private/4.1-route53-private-zone/README.md#byo--reuse-an-existing-route53-private-zone) |
| `4-dns-tls/private/4.2-out-of-cluster-tls/` | `private_ca_arn` (still apply the module — it does cert issuance + Secret distribution) | [aws/4-dns-tls/private/4.2-out-of-cluster-tls/README.md](../aws/4-dns-tls/private/4.2-out-of-cluster-tls/README.md#byo--reuse-an-existing-private-ca) |
| `5-pcg/flux/` | Can't skip — the gateway itself. Can't skip — pick one of the two modes. | [aws/5-pcg/flux/README.md](../aws/5-pcg/flux/README.md#byo--you-cant-skip-this-module) |
| `5-pcg/fluxless/` | Can't skip — the gateway itself. Can't skip — pick one of the two modes. | [aws/5-pcg/fluxless/README.md](../aws/5-pcg/fluxless/README.md#byo--you-cant-skip-this-module) |

## Common BYO scenarios

### "I already have a VPC and EKS cluster"

Most common enterprise case. Set in your tfvars:
```hcl
vpc_id       = "vpc-0abcdef1234567890"
subnet_ids   = ["subnet-aaa", "subnet-bbb", "subnet-ccc"]
cluster_name = "my-existing-cluster"
```
Skip `1-vpc/` and `2-eks/`. Continue from `3-ingress/` onward.

### "I have my own ingress (NGINX Ingress Controller / Traefik / Istio)"

Skip `3-ingress/reverse-proxy-within-cluster/*` entirely. Create an `Ingress` resource yourself pointing to the gateway's Service (`pipeline-control-gateway` in the `newrelic` namespace) on the right ports (`4318` OTLP HTTP, `4317` OTLP gRPC, `80` NR-proprietary).

### "I have cert-manager with a working ClusterIssuer"

Skip `4-dns-tls/cert-manager/4.1-installer/`. In [`4.3-pcg-certificate`](../aws/4-dns-tls/cert-manager/4.3-pcg-certificate/)'s tfvars, set `issuer_name = "your-clusterissuer"`.

### "I have my own gateway server cert as a K8s Secret"

Skip both `4-dns-tls/cert-manager/*` submodules. Set `tls_secret_name = "your-tls-secret"` in downstream tfvars. Your Secret must be `kubernetes.io/tls` type with keys `tls.crt` + `tls.key`, and SANs must cover the Service DNS names the gateway uses.

### "I have an AWS Private CA I want to reuse"

Apply [`4.2-out-of-cluster-tls`](../aws/4-dns-tls/private/4.2-out-of-cluster-tls/) with `private_ca_arn = "arn:aws:acm-pca:..."`. Avoids the flat monthly CA charge; certificate issuance still runs and still bills per certificate.

### "I have my own Route53 private zone"

Skip `4-dns-tls/private/4.1-route53-private-zone/`. Set `route53_zone_id` in downstream tfvars. Your zone must be associated with the VPC that the gateway and its senders resolve DNS in.

## Prerequisites for any BYO path

Regardless of which modules you skip, your existing infra must meet the requirements listed in each module's BYO section. Common ones:

- **VPC:** private subnets in ≥ 2 AZs, subnets tagged `kubernetes.io/role/internal-elb=1`, subnets tagged `kubernetes.io/cluster/<cluster-name>=shared` for each cluster
- **EKS:** Kubernetes 1.29+, OIDC provider enabled
- **Ingress:** IngressClass registered matching what downstream Ingress resources reference (default `alb`, `nginx`, or `kong`)
- **cert-manager:** version 1.13+, ClusterIssuer (not namespace-scoped Issuer)
- **ACM Private CA:** state `ACTIVE`, same region as clusters
- **Route53:** private hosted zone associated with the shared VPC

---

# Azure

The same rule applies on Azure: skip a module's `terraform apply`, set a few variables, run the rest normally. The full table with links is in [`azure/README.md`](../azure/README.md#byo-bring-your-own); this is the map. For a BYO intra-cluster run, copy [`azure/intra-cluster-byo.tfvars.example`](../azure/intra-cluster-byo.tfvars.example), which lists every variable and which modules to skip.

## Skip matrix (Azure)

| Module | To skip / reuse, set | Detailed README |
|---|---|---|
| `1-network/` | Skip. In `2-aks`: `node_subnet_id`, `resource_group_name`. In `3-ingress/agic`: `appgw_subnet_id`. In `4.1`: `vnet_id`. | [azure/1-network](../azure/1-network/README.md#byo-reuse-an-existing-vnet) |
| `2-aks/` | Skip. `cluster_name` + `resource_group_name` everywhere (modules look the cluster up by name) | [azure/2-aks](../azure/2-aks/README.md#byo-reuse-an-existing-aks-cluster) |
| `3-ingress/agic/` | `appgw_subnet_id` for an existing subnet. **An existing Application Gateway / AGIC is not supported**: skip the module and set `ingress_class_name` / `ingress_annotations` in `5-pcg` | [azure/3-ingress/agic](../azure/3-ingress/agic/README.md#byo) |
| `3-ingress/nginx/` | Skip and use your own ingress, or `nginx_tls_enabled` / `tls_secret_name` | [azure/3-ingress/nginx](../azure/3-ingress/nginx/README.md#byo-reuse-your-own-ingress--reverse-proxy) |
| `3-ingress/kong/` | Skip and use your own Kong (`ingressClassName: kong`); layered mode: `proxy_tls_enabled = false` | [azure/3-ingress/kong](../azure/3-ingress/kong/README.md#byo-reuse-an-existing-kong) |
| `4-dns-tls/cert-manager/4.1-installer/` | Skip; `issuer_name`, `issuer_kind`, `ca_secret_name`, `ca_public_configmap_name` in `4.3` | [4.1](../azure/4-dns-tls/cert-manager/4.1-installer/README.md#byo-reuse-an-existing-cert-manager) |
| `4-dns-tls/cert-manager/4.2-cluster-issuer/` | `create_internal_ca = false`, or skip | [4.2](../azure/4-dns-tls/cert-manager/4.2-cluster-issuer/README.md#byo-reuse-an-existing-issuer) |
| `4-dns-tls/cert-manager/4.3-pcg-certificate/` | Skip; `tls_secret_name` in `3-ingress/nginx` (and create `pcg-ca-bundle` yourself) | [4.3](../azure/4-dns-tls/cert-manager/4.3-pcg-certificate/README.md#byo-reuse-an-existing-tls-cert-for-the-gateway) |
| `4-dns-tls/private/4.1-private-dns-zone/` | Apply with `vnet_id`; or skip and set `private_dns_zone_name` + `private_dns_zone_resource_group_name` in `5-pcg` | [4.1](../azure/4-dns-tls/private/4.1-private-dns-zone/README.md#byo) |
| `4-dns-tls/private/4.2-out-of-cluster-tls/` | `ca_cert_pem` + `ca_private_key_pem` (still apply); or skip and create the two Secrets yourself | [4.2](../azure/4-dns-tls/private/4.2-out-of-cluster-tls/README.md#byo-reuse-your-own-ca-or-certificates) |
| `5-pcg/flux/`, `5-pcg/fluxless/` | Can't skip: this is the gateway. Set `ingress_class_name`, `ingress_annotations`, DNS and TLS Secret variables. | [flux](../azure/5-pcg/flux/README.md#byo-you-cant-skip-this-module) |

## Common Azure scenarios

- **"I already have a VNet and an AKS cluster."** Skip `1-network` and `2-aks`. Set `cluster_name` and `resource_group_name` (and `appgw_subnet_id` for out-of-cluster). Continue from module 3.
- **"I have my own ingress controller."** Skip `3-ingress/*`. Create your own Ingress to Service `pipeline-control-gateway` in `newrelic` (OTLP HTTP to port 4318; `/metric/v1`, `/v1/accounts/events`, `/agent_listener` and `/` to port 80; gRPC to 4317). Validated intra-cluster with Traefik.
- **"I have cert-manager and an issuer."** Skip `4.1` (and `4.2`). A namespaced `Issuer` works with `issuer_kind = "Issuer"`; its CA Secret must be in the same namespace. The ConfigMap named in `ca_public_configmap_name` must hold your CA's public certificate under `ca.crt`.
- **"I have my own gateway TLS certificate."** Skip `4.3`, but **create `pcg-ca-bundle` yourself**: skipping `4.3` also skips it.
- **"I have corporate PKI."** Out-of-cluster: pass `ca_cert_pem` and `ca_private_key_pem` to `4.2`, or create `pcg-agic-tls-secret` and `pcg-ca-bundle` yourself.
- **"I have a private DNS zone."** Skip `4.1`; set the zone name and resource group in `5-pcg`. The zone must be linked to every VNet that has a sender or a gateway.

## Prerequisites for any Azure BYO path

- **AKS:** local accounts enabled (the modules use the admin client certificate), API server reachable from where you run Terraform, and for out-of-cluster the OIDC issuer and Workload Identity enabled.
- **Network:** outbound connectivity to New Relic and the registries; for out-of-cluster a dedicated, empty Application Gateway subnet and node subnets that can reach it. The modules do not validate that a subnet you supply is suitable (for example not delegated to another service); a wrong subnet fails at apply time, not plan time.
- **Permissions:** you can create role assignments on the subnets (modules 2 and 3) and write to the DNS zone. Without that, apply fails with `AuthorizationFailed`.
- **cert-manager (intra-cluster):** version 1.13 or newer and a `ClusterIssuer` (or an `Issuer` in the gateway namespace).
- **Private DNS:** zone linked to every VNet that has a sender or a gateway.

> **Test status.** The intra-cluster BYO paths (existing network, AKS, cert-manager issuer, TLS Secret, own ingress, CA-bundle skip) were applied live. The out-of-cluster BYO paths were also applied live: existing network (OC-9) and clusters (OC-10), private DNS zone (OC-11), own CA chain and own certificates (OC-12a/b), and own ingress controller via ingress-nginx (OC-13).
