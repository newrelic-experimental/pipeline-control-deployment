# 5-pcg/fluxless/

Installs the Pipeline Control gateway via two Helm charts, no Flux, no cluster-admin RBAC. Azure equivalent of [`aws/5-pcg/fluxless`](../../../aws/5-pcg/fluxless/) — the charts themselves are identical across clouds (same repository, same chart names, same verified versions); only the cluster-lookup/provider wiring differs.

## ⚠️ Real prerequisite before this can apply at all

`agent_control_values_file` and `pcg_values_file` are **required, with no default** — they're the two `values.yaml` files downloaded from the New Relic install wizard (Fluxless mode shows two downloads), and they contain your actual fleet configuration and license key. This module cannot `terraform plan`/`apply` successfully without both files existing at the paths you provide. There is no way to fabricate working stand-ins for these — get them from the New Relic UI first.

## Ordering — this must apply before azure/3-ingress/nginx (intra-cluster)

This applies to the intra-cluster NGINX/Kong path only; out-of-cluster, `3-ingress/agic` is applied *before* this module. NGINX's config resolves this module's gateway Service DNS name at container startup. If NGINX is applied first, it crash-loops with `host not found in upstream`. Apply this module, confirm the gateway pod is `Running`, **then** apply (or re-apply with `nginx_tls_enabled = true`) `azure/3-ingress/nginx`.

## Chart versions, verified against the real public chart

| Chart | Version pinned here |
|---|---|
| `agent-control-deployment` | `1.7.17` |
| `pipeline-control-gateway` | `2.5.0` (confirmed earlier in this build: no ingress templates, `ClusterIP`-only Service, ports `nr-http=80`→`8080`, `otlp-http=4318`, `otlp-grpc=4317`) |

## Deployment vs. DaemonSet

Controlled entirely by `pcg_values_file` (`daemonset.enabled: true/false` in that file) — no Terraform-level branching, same as the AWS module.

## Out-of-cluster only: the AGIC Ingress object

`create_agic_ingress` defaults to `false` (intra-cluster needs no Ingress). For the **out-of-cluster** topology set it to `true`: this module hand-writes the `Ingress` object that `azure/3-ingress/agic`'s AGIC controller watches and uses to configure the Application Gateway — the same reasoning as the AWS repo's hand-written ALB `Ingress`, since the real chart ships no ingress logic of its own.

## What it creates

**Both topologies:**
1. `newrelic` namespace (only if `create_pcg_namespace = true`; normally `4.3-pcg-certificate` or `4.2-out-of-cluster-tls` owns it)
2. `helm_release.agent_control`: `agent-control-deployment` with `agent_control_values_file`
3. `time_sleep.wait_for_agent_control`
4. `helm_release.pcg`: `pipeline-control-gateway` with `pcg_values_file`
5. `time_sleep.wait_for_pcg`

**Out-of-cluster additions:**
6. `kubernetes_ingress_v1.pcg_agic` (`create_agic_ingress = true`): host `pcg_hostname`, `spec.tls` from `pcg_agic_tls_secret_name`, `ssl-redirect`, backend protocol HTTP. Paths `/v1/traces`, `/v1/metrics`, `/v1/logs` go to the OTLP HTTP port; `/metric/v1`, `/v1/accounts/events`, `/agent_listener` and `/` go to the New Relic receiver port
7. `azurerm_private_dns_a_record.pcg` (`create_private_dns_record = true`): `pcg_hostname` → `appgw_private_ip`. No wait-and-read-back is needed because the Application Gateway IP is static
8. Optional (`create_grpc_internal_lb = true`): see below

## Usage — out-of-cluster

```bash
cd azure/5-pcg/fluxless
terraform init
terraform apply -var-file=../../out-of-cluster-pcg.tfvars -var="agent_control_values_file=./agent-control-values.yaml"
```

`out-of-cluster-pcg.tfvars` sets `create_agic_ingress = true` and `create_private_dns_record = true`. Terraform targets the cluster named by `cluster_name`, not your current kubectl context.

### Optional: OTLP gRPC through an internal load balancer

gRPC (4317) is not routed through the Application Gateway. Set `create_grpc_internal_lb = true` to create the internal (layer 4) Service `pcg-grpc-internal` and a DNS record for `grpc_hostname` (default `pcg-grpc.internal.newrelic`). This path is **plaintext** (no TLS option), inside the VNet. Use `grpc_lb_subnet_name` to place the load balancer in a specific subnet (the cluster identity may then need a network role on it). Outputs: `grpc_endpoint`, `grpc_internal_lb_ip`.

## Verify after apply

```bash
kubectl get pods -n newrelic
# pipeline-control-gateway-xxxxx  1/1 or 2/2 Running
# agent-control-deployment-xxxxx  Running
```

## BYO: you can't skip this module

This is the gateway itself; pick `flux` **or** `fluxless`. What you can bring:

- **Your own ingress controller:** set `ingress_class_name` and `ingress_annotations` (out-of-cluster topology only).
- **Your own namespace:** set `create_pcg_namespace = false` (the default) and create `newrelic` yourself, or let `4.3-pcg-certificate` / `4.2-out-of-cluster-tls` create it.
- **Your own private DNS zone:** `private_dns_zone_name` and `private_dns_zone_resource_group_name`, with `create_private_dns_record = true`.
- **Your own TLS Secret (out-of-cluster):** `pcg_agic_tls_secret_name`.

## Cleanup

```bash
cd azure/5-pcg/fluxless
terraform destroy -var-file=../../out-of-cluster-pcg.tfvars -var="agent_control_values_file=./agent-control-values.yaml"
```

Destroy this module **first** in the stack. If a namespace is left `Terminating`, Flux-style finalizers with no controller are the usual cause (patch `{"metadata":{"finalizers":null}}`). In cert-manager mode `4.3-pcg-certificate` owns the `newrelic` namespace; see its destroy notes in [`../../4-dns-tls/cert-manager/README.md`](../../4-dns-tls/cert-manager/README.md).

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `context deadline exceeded`, pods `ContainerCreating`, `configmap "pipeline-control-gateway-custom-config" not found` | Fleet was created for the other install mode | Use the mode the fleet was created with, or create a new fleet and re-download both values files |
| `register-system-identity`: `418 Unauthorized IP address` | `nrStaging: true` in the values file | Use the prod values |
| `register-system-identity`: `400 ... Expired client...` | Stale wizard credentials | Download fresh values files and re-apply |
| Ingress has no ADDRESS, or HTTPS times out with only `placeholder-listener` | AGIC cannot update the gateway (`ApplicationGatewayInsufficientPermissionOnSubnet`) | Module 3 grants Network Contributor on the gateway subnet; restart AGIC after granting. After an Application Gateway stop/start, restart AGIC too |
| Private DNS name does not resolve from the apps cluster | Zone not linked to the apps cluster's VNet, or record not created | Check `4.1` links and `create_private_dns_record = true` |
| Gateway pods `Pending` | Not enough node capacity (about 1 CPU / 2 GiB per pod) | Raise `node_pool.node_count` or lower the pod resources |

See also the full [Troubleshooting table](../../README.md#troubleshooting).

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. `gateway_service_dns` output is what `azure/3-ingress/nginx`'s upstream directives actually resolve.
