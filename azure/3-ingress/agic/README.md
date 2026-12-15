# 3-ingress/agic/

Builds the real Application Gateway and installs AGIC (Application Gateway Ingress Controller) to configure it based on Kubernetes `Ingress` objects created later in module 5.

## Structural reversal vs. AWS's ALB Controller

AWS's `3-ingress/alb` installs a controller that **creates and configures** the ALB from nothing, reacting to an `Ingress` object. Here, Terraform must build the Application Gateway **first**, with a placeholder listener (Application Gateway cannot be created with zero listeners/rules) — AGIC then only **edits** that already-existing gateway once real `Ingress` objects exist in module 5.

## Verified against the real chart before writing this

Fetched the actual `ingress-azure` chart (`Azure/application-gateway-kubernetes-ingress`, pinned `1.9.13`) rather than assuming:

- `armAuth.type = "workloadIdentity"` + `armAuth.identityClientID` is a real, documented, current option — not the legacy `aadPodIdentity` path.
- The chart creates its **own** `ServiceAccount`, with the correct `azure.workload.identity/use: "true"` label *and* the correct `azure.workload.identity/client-id` annotation already wired from `armAuth.identityClientID`. No separate `kubernetes_service_account` Terraform resource is needed.
- The chart also applies that same label to the **AGIC pod itself** automatically when `armAuth.type = "workloadIdentity"` — both halves of the "two places need the label" Workload Identity requirement are handled by the chart, not by us.

**Chart source:** AGIC is installed from the OCI registry `oci://mcr.microsoft.com/azure-application-gateway/charts` (pinned to `1.9.13`). The older blob-storage Helm repository (`appgwingress.blob.core.windows.net`) is closed and returns `409 Public access is not permitted`.

## TLS

This module creates the Application Gateway with a **placeholder** HTTP listener on port `80` (`var.placeholder_listener_port`), bound to the private frontend, because Azure will not create a gateway with no listener or rule. There is deliberately no `ssl_certificate` block and no HTTPS listener in Terraform.

The real listeners are built by AGIC. When module 5 creates the gateway's `Ingress` (with `spec.tls`), AGIC reads the certificate from the Kubernetes Secret named there (`pcg-agic-tls-secret`, written by [`4-dns-tls/private/4.2-out-of-cluster-tls`](../../4-dns-tls/private/4.2-out-of-cluster-tls/README.md)) and programs HTTP and HTTPS listeners (named `fl-...`) on the gateway. Until that Ingress exists, only the placeholder is present.

Apply order: this module, then `4.1`, then `4.2`, then module 5.

## Re-applying this module is safe

Once AGIC runs, it owns the gateway's listeners, rules, backend pools, settings, probes, ports and certificates (and tags the gateway). The Terraform resource ignores those (`lifecycle.ignore_changes`), so re-applying this module, for example after changing the AGIC roles, does not put the placeholders back or remove AGIC's HTTPS listener. Changing `placeholder_listener_port` after the first apply has no effect for the same reason.

If the gateway was changed outside AGIC and it does not rebuild by itself, restart it: `kubectl --context pcg-cluster -n kube-system rollout restart deploy/ingress-azure`.

## Why two frontend IPs

- `public-frontend` — mandatory by Azure's `Standard_v2`/`WAF_v2` SKU, used only for Azure's own management/health-probe traffic. No listener is ever bound to it.
- `private-frontend` — the real one, a static private IP (`var.appgw_private_ip`, default `10.0.0.10`) inside the dedicated subnet from module 1. This is the address agents actually connect to, and the one module 4's DNS A-record should point at.

## Permissions granted to AGIC

AGIC's identity gets four small **custom roles** (no `Contributor`, no `Network Contributor`, no `Reader`), each at the narrowest scope that needs it:

| Role (`<cluster>-agic-...`) | Scope | Actions | Why |
|---|---|---|---|
| `appgw` | the Application Gateway | `applicationGateways/read`, `write`, `backendhealth/action`, `getBackendHealthOnDemand/action` | AGIC re-writes the gateway on each reconcile and reads backend health |
| `subnet-join` | the gateway's subnet | `virtualNetworks/subnets/join/action` | Azure checks it on every gateway write (`ApplicationGatewayInsufficientPermissionOnSubnet` without it) |
| `publicip-join` | the gateway's public frontend IP | `publicIPAddresses/read`, `publicIPAddresses/join/action` | AGIC reads that IP, and Azure checks `join` on every write (without `read`, AGIC logs `AuthorizationFailed ... publicIPAddresses/read`) |
| `rg-read` | the resource group | `resourceGroups/read` | Discover the gateway; does not allow reading other resources |

Azure RBAC cannot be limited to "listeners and backend pools": they are properties of the gateway and AGIC edits them by re-writing the whole gateway, so write on the gateway itself is the narrowest grant that works. The roles remove everything else `Contributor` allowed (deleting the gateway, other resource types) and the subnet-wide and resource-group-wide rights.

**Verified on a real deployment** (HTTPS listener programmed, backends Healthy). One harmless warning remains with Azure CNI clusters: `failed to reconcile kubenet CNI ... routeTables/read`. It only applies to kubenet clusters and can be ignored.

**If you change the roles, verify again.** The action lists were assembled from Microsoft's AGIC documentation and Azure's own checks. If AGIC logs `AuthorizationFailed`, the log names the missing action; add it to the matching role in `main.tf` and note it here. Checks that exercise all paths: HTTPS listener from module 5, the private frontend, and (if used) the gRPC internal load balancer path.

## Prerequisites from earlier modules

- Module 1 must have been applied with `create_appgw_subnet = true` — this module's `appgw_subnet_id` lookup (by name, `<name>-appgw`) fails otherwise.
- Module 2 must already exist — this module looks up its `oidc_issuer_url` directly via a `data "azurerm_kubernetes_cluster"` lookup, same pattern as module 2 looking up module 1's subnet.

## BYO

**Existing subnet:** set `appgw_subnet_id` to a dedicated Application Gateway subnet you already have (see the requirements in [`1-network/README.md`](../../1-network/README.md#byo-reuse-an-existing-vnet)). Module 3 skips the name lookup.

**Existing Application Gateway or AGIC: not supported.** This module always creates its own Application Gateway and installs AGIC (chart `ingress-azure` from `oci://mcr.microsoft.com/azure-application-gateway/charts`). If you already run a different ingress controller or load balancer, skip this module and use your own:

1. Skip `3-ingress/agic`.
2. In `5-pcg/*` tfvars set:
   ```hcl
   create_agic_ingress       = true
   ingress_class_name        = "nginx"                      # your IngressClass
   ingress_annotations       = { "nginx.ingress.kubernetes.io/ssl-redirect" = "true" }
   create_private_dns_record = true
   appgw_private_ip          = "<private IP of your load balancer>"
   ```
3. Your controller must read the TLS Secret named by `pcg_agic_tls_secret_name` (default `pcg-agic-tls-secret`) from the Ingress's `spec.tls` and route to Service `pipeline-control-gateway` in `newrelic` (ports 4318 OTLP HTTP, 80 NR-proprietary).

Or skip the Ingress entirely (`create_agic_ingress = false`) and create your own.

## Usage

```bash
cd azure/3-ingress/agic
terraform init
terraform apply -var-file=../../out-of-cluster-pcg.tfvars     # about 10 minutes (Application Gateway)
```

Apply on the pcg cluster only: the module targets the cluster named by `cluster_name` in the tfvars (`out-of-cluster-pcg.tfvars`).

## Verify

```bash
kubectl --context pcg-cluster -n kube-system get pods | grep ingress-azure     # AGIC Running
az network application-gateway show -g <rg> -n <appgw> --query "frontendIPConfigurations[].{n:name,ip:privateIPAddress}" -o table
```

Before `5-pcg` is applied only `placeholder-listener` exists. After `5-pcg` creates the Ingress, expect `fl-...` listeners (Http + Https):

```bash
az network application-gateway http-listener list -g <rg> --gateway-name <appgw> -o table
```

## Cleanup

```bash
terraform destroy -var-file=../../out-of-cluster-pcg.tfvars      # several minutes
```

Destroy `5-pcg` first so the Ingress is removed while AGIC is still running.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `ApplicationGatewayDeprecatedTlsVersionUsedInSslPolicy` | Azure rejects the default TLS policy | Fixed: module sets `AppGwSslPolicy20220101` |
| AGIC Helm `409 Public access is not permitted` | Old chart repo closed | Fixed: OCI chart from MCR (`1.9.13`) |
| Only `placeholder-listener`, HTTPS times out; AGIC logs `ApplicationGatewayInsufficientPermissionOnSubnet` | AGIC identity lacks `subnets/join/action` on the gateway subnet | Fixed: the `subnet-join` custom role is granted on the subnet; restart AGIC after granting |
| After stopping and starting the Application Gateway, no listeners | AGIC keeps stale state | `kubectl -n kube-system rollout restart deploy/ingress-azure` |
| NSG error on the gateway subnet | Azure requires `GatewayManager` inbound on 65200-65535 | Module 1 creates that rule; BYO subnets need it |

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. Key outputs consumed downstream:

- `private_frontend_ip` — consumed by module 4 to write the Private DNS A-record immediately (no wait needed, unlike AWS's dynamic ALB hostname)
- `agic_service_account` — for reference when debugging Workload Identity issues
