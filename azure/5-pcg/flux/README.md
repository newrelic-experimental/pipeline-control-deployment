# 5-pcg/flux/

Installs the Pipeline Control gateway via Agent Control Bootstrap, which installs Flux and hands it your fleet config -- Flux then owns the gateway's ongoing lifecycle (scaling, version upgrades), not Terraform. Azure equivalent of [`aws/5-pcg/flux`](../../../aws/5-pcg/flux/). Variable defaults here were copied directly from the real AWS module's `variables.tf`, re-read for this build rather than from memory.

## Flux vs. Fluxless — pick one, not both

| | Flux (this module) | Fluxless (`../fluxless/`) |
|---|---|---|
| Charts installed | 1 (`agent-control-bootstrap`) | 2 (`agent-control-deployment` + `pipeline-control-gateway`) |
| Values files needed | 1 | 2 |
| Who scales/upgrades the gateway | New Relic, via Flux | You, via `pcg_values_file` + re-apply |
| RBAC needed | cluster-admin (Flux manages Helm releases cluster-wide) | Namespace-scoped |

The mode is a property of the **gateway fleet** you created in the New Relic UI — if you're reusing an existing fleet, check how many `values.yaml` files the install wizard offers you (one = Flux, two = Fluxless) rather than picking freely.

## ⚠️ Real prerequisite before this can apply at all

`pcg_values_file` is **required, no default** — same reasoning as Fluxless's two values files. Save it at:
```
azure/5-pcg/flux/pcg-values.yaml
```
and point `pcg_values_file = "./pcg-values.yaml"` at it in `azure/intra-cluster.tfvars`. Already covered by the repo's `*values.yaml` gitignore pattern.

## Why this module's wait is longer than Fluxless's

Fluxless's `time_sleep` only needs to cover Helm's own install time for a chart Terraform directly controls. This module's `helm_release` only confirms **Agent Control Bootstrap itself** came up successfully — the actual gateway Deployment/Service gets created by Flux afterward, asynchronously, completely outside Terraform's visibility. The longer default wait (`180s` vs. Fluxless's shorter one) is extra margin for that handoff, not a guarantee — Flux could still take longer on a slow cluster.

## Ordering — same as Fluxless

Must apply before `azure/3-ingress/nginx` (NGINX resolves the gateway's Service DNS at startup) and after `4.3-pcg-certificate` (owns the `newrelic` namespace this module's gateway lands in).

## Out-of-cluster only: the AGIC Ingress object

Same pattern as the Fluxless module: `create_agic_ingress` defaults to `false` (intra-cluster needs no Ingress); set it to `true` for the **out-of-cluster** topology, together with `create_private_dns_record = true`. The optional gRPC internal load balancer (`create_grpc_internal_lb`) works the same way too. See [`../fluxless/README.md`](../fluxless/README.md#what-it-creates) for what each flag creates.

```bash
cd azure/5-pcg/flux
terraform init
terraform apply -var-file=../../out-of-cluster-pcg.tfvars
```

## Verify after apply

```bash
kubectl get pods -n newrelic-agent-control
# agent-control-bootstrap pods Running

kubectl get pods -n newrelic
# pipeline-control-gateway-xxxxx -- appears once Flux finishes reconciling,
# may take longer than the time_sleep wait above
```

## BYO: you can't skip this module

This is the gateway itself; pick `flux` **or** `fluxless`. What you can bring:

- **Your own ingress controller:** set `ingress_class_name` and `ingress_annotations` (out-of-cluster topology only).
- **Your own namespace:** set `create_pcg_namespace = false` (the default) and create `newrelic` yourself, or let `4.3-pcg-certificate` / `4.2-out-of-cluster-tls` create it.
- **Your own private DNS zone:** `private_dns_zone_name` and `private_dns_zone_resource_group_name`, with `create_private_dns_record = true`.
- **Your own TLS Secret (out-of-cluster):** `pcg_agic_tls_secret_name`.

## Cleanup

```bash
cd azure/5-pcg/flux
terraform destroy -var-file=../../out-of-cluster-pcg.tfvars
```

Destroy this module **first** so Flux objects (`HelmChart`, `HelmRelease`, `HelmRepository`) are removed while their controller still exists. If a namespace sticks in `Terminating`, patch `{"metadata":{"finalizers":null}}` on those objects.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `namespaces "newrelic-agent-control" already exists` | Leftover from a failed apply | Delete the namespace and re-apply |
| Gateway pods never appear after apply | Flux still reconciling (it runs after Terraform returns) or the fleet is a Fluxless fleet | Wait; check `kubectl -n newrelic-agent-control get pods`. A Fluxless fleet needs `fluxless/` |
| `register-system-identity` `418` / `400` | Staging values file / stale credentials | Use prod values; download fresh files |
| HTTPS times out, only `placeholder-listener` | AGIC permissions or AGIC needs a restart after Application Gateway stop/start | See the Fluxless troubleshooting table |

## Inputs / Outputs

See `variables.tf` / `outputs.tf`.
