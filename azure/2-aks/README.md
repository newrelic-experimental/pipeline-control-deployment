# 2-aks/

Creates the AKS cluster inside the subnet module 1 (`azure/1-network`) created. Azure equivalent of [`aws/2-eks`](../../aws/2-eks/).

## Naming / BYO — mirrors module 1 and `aws/2-eks`

Same `cluster_name` / `vnet_name` resolution as module 1. If `node_subnet_id` is left empty, this module looks up module 1's subnet **by name** (`<name>-<cluster_name>-nodes`) instead of by tag — Azure doesn't need tag-based discovery the way AWS's EKS/ALB tooling does. Pass `node_subnet_id` directly (e.g. module 1's `node_subnet_ids[cluster_name]` output) to skip the lookup, or for a true BYO subnet.

## Two Azure-specific requirements this module handles that AWS has no equivalent for

1. **The identity/subnet chicken-and-egg problem.** A `SystemAssigned` cluster identity doesn't exist until the cluster itself is created — but AKS needs permission on the node subnet *before* it can place nodes there. This module avoids that by creating a `azurerm_user_assigned_identity` first, granting it **Network Contributor** on the subnet, and only then creating the cluster referencing that identity.
2. **The kubelet identity requirement.** When a cluster's identity is user-assigned (as above), AKS cannot auto-provision a kubelet identity for the nodes the way it can with `SystemAssigned`. This module creates a second identity explicitly, plus a **Managed Identity Operator** role assignment so the cluster identity is allowed to hand it out to nodes.

Both of these are required for `terraform apply` to succeed at all with a custom VNet/subnet — they're not optional hardening, they're how AKS actually works with pre-existing networking.

## Zone resilience — read this before assuming "same as AWS"

Setting `availability_zones` (default `["1", "2", "3"]`) spreads the default node pool's **VMs** across zones. It does **not** automatically spread your **pods** the same way — Kubernetes' scheduler won't do that on its own. You still need `topologySpreadConstraints` (keyed on `topology.kubernetes.io/zone`) on every Deployment that needs to survive a zone outage — that's a module 5 (Helm values) concern, not something this module can set for you.

Also note module 1's known limitation: if using the default single shared NAT Gateway, outbound egress is **not** zone-redundant even once your nodes and pods are correctly spread — see `azure/1-network/README.md`.

## Node pools

One mandatory `default_node_pool`, configured via `var.node_pool` (defaults: `Standard_D4s_v3`, autoscaling 3–6 nodes). Additional pools can be added via `extra_node_pools` (a map, same shape as `aws/2-eks`'s `node_groups` variable) — empty by default.

## Two-cluster topology (out-of-cluster)

Apply this module twice — once per cluster — the same way `aws/2-eks` is applied twice via Terraform workspaces:

```bash
cd azure/2-aks
terraform workspace new pcg-cluster  && terraform apply -var-file=../intra-cluster.tfvars -var="cluster_name=pcg-cluster"
terraform workspace new apps-cluster && terraform apply -var-file=../intra-cluster.tfvars -var="cluster_name=apps-cluster"
```

Each workspace looks up its own matching subnet from module 1 by name, as long as module 1 was applied with both names in `node_subnet_names`.

## Azure-only quirk: the hidden node resource group

Creating this cluster auto-creates a second resource group (`node_resource_group` output, named `MC_<rg>_<cluster>_<region>`) holding the actual VM scale sets, NICs, and disks. You never manage it directly in Terraform — if you go looking in the Azure Portal and see a resource group you didn't define, that's it.

## BYO: reuse an existing AKS cluster

**Skip this module** if you already have an AKS cluster. Every later module looks the cluster up by name (`data "azurerm_kubernetes_cluster"`), so you only set:

```hcl
cluster_name        = "my-existing-aks"
resource_group_name = "<resource group that holds the cluster>"
```

If you also reuse a VNet, see [`1-network/README.md`](../1-network/README.md#byo-reuse-an-existing-vnet).

### What your existing cluster must have

| Requirement | Why |
|---|---|
| Local accounts enabled (not Azure AD-only) | The modules' `kubernetes`/`helm` providers authenticate with the cluster's admin client certificate from `kube_config` |
| API server reachable from where you run Terraform | A private cluster needs a runner inside the network (or use `api_server_authorized_ip_ranges` for public ones) |
| OIDC issuer and Workload Identity enabled (out-of-cluster only) | Module 3 creates a federated credential from the cluster's `oidc_issuer_url` |
| Node capacity for the gateway (about 1 CPU and 2 GiB per gateway pod; 2 replicas minimum recommended) | Pods stay `Pending` otherwise |
| You can run `az aks get-credentials` | For kubectl and k9s |

Enable the identity features on an existing cluster with:

```bash
az aks update -g <rg> -n <cluster> --enable-oidc-issuer --enable-workload-identity
```

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. Key outputs consumed downstream:

- `oidc_issuer_url` — consumed by module 3-ingress for Workload Identity setup
- `node_subnet_id` — the subnet actually used (useful to confirm the BYO lookup resolved correctly)
- `host` / `cluster_ca_certificate` / `kube_config_raw` — for configuring the `kubernetes`/`helm` providers in modules 3 and 5 (all marked sensitive)
- `configure_kubectl` — the `az aks get-credentials` command to run locally
