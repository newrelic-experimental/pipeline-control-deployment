# 5-pcg/ — gateway install

Installs the Pipeline Control gateway. Pick ONE mode based on your Kubernetes requirements.

The two modes differ in **who owns the gateway's infrastructure lifecycle**. Your pipeline configuration (sampling, filters, transforms) arrives from the New Relic UI either way. What changes is whether New Relic can also manage the gateway's scaling and version for you.

## `flux/` — Agent Control in Flux mode

- Installs the `agent-control-bootstrap` Helm chart (single chart)
- Agent Control installs Flux in the cluster, and Flux manages the gateway's Deployment and Service
- Replicas, CPU target and gateway version are managed from the New Relic UI; New Relic rolls out upgrades
- **Requires cluster-admin RBAC**, because Flux manages Helm releases cluster-wide

**Use when:** you can grant cluster-admin and you want New Relic to manage scaling and version.

## `fluxless/` — Agent Control Deployment + gateway chart directly

- Installs TWO Helm charts (no Flux): `agent-control-deployment` then `pipeline-control-gateway`
- Namespace-scoped RBAC, no cluster-admin
- You own scaling and version in `pcg-values.yaml`
- The gateway runs as `Deployment` or `DaemonSet`, chosen in the values file (no Terraform branching)

**Use when:** you need namespace-scoped RBAC, share the cluster with other workloads, or must own gateway upgrades.

> **Scaling fields are seeded once.** In Fluxless mode the replica and CPU-target values from the install wizard seed the HPA at install time only. Change them in `pcg-values.yaml` and re-apply.

## Identical out-of-cluster interface

Both modules take the same out-of-cluster flags, so they are drop-in replacements for each other:

| Flag | Effect |
|---|---|
| `create_agic_ingress` | Creates the `pcg-agic` Ingress (TLS Secret + path routing) that AGIC turns into Application Gateway rules |
| `create_private_dns_record` | Creates the A-record `pcg_hostname` → `appgw_private_ip` in the Private DNS zone |
| `create_grpc_internal_lb` | Optional internal Azure load balancer for OTLP gRPC (4317), plaintext, with its own DNS record |
| `ingress_class_name`, `ingress_annotations` | Use your own ingress controller instead of AGIC |

Both also work for intra-cluster: leave the `create_*` flags at their default `false` and the module just installs the gateway.

## Which to pick

The mode is a property of the **gateway fleet**.

- **New fleet:** choose from your constraints (cluster-admin and New Relic-managed scaling → Flux; namespace-scoped RBAC or self-managed upgrades → Fluxless).
- **Existing fleet:** match it. Count the `values.yaml` files the wizard offers:

| Wizard offers | Mode | Module |
|---|---|---|
| One `values.yaml` | Flux | `flux/` |
| Two (`agent-control-deployment` + `pipeline-control-gateway`) | Fluxless | `fluxless/` |

Installing the wrong mode for a fleet makes the gateway pods hang in `ContainerCreating` (`configmap "pipeline-control-gateway-custom-config" not found`). See the [Troubleshooting table](../README.md#troubleshooting).

## Values files are credentials

The wizard's `values.yaml` files contain your ingest license key and fleet identity. They are gitignored (`*values.yaml`); never commit them or paste them into logs or tickets.
