# 1-network/

Creates the Azure networking foundation for the Pipeline Control Gateway: a Resource Group, a Virtual Network, one node subnet per cluster, and a shared NAT Gateway for outbound internet. This is the Azure equivalent of [`aws/1-vpc`](../../aws/1-vpc/).

## Naming — mirrors `aws/1-vpc` exactly

| AWS (`1-vpc`) | Azure (`1-network`) | Behavior |
|---|---|---|
| `cluster_name` (default `"pcg-cluster"`) | `cluster_name` (default `"pcg-cluster"`) | Drives every resource name by default |
| `vpc_name` (default `""`) | `vnet_name` (default `""`) | Optional override, falls back to `cluster_name` — set this when the VNet is shared across multiple clusters |
| `shared_cluster_names` (default `[]`, falls back to `[cluster_name]`) | `node_subnet_names` (default `[]`, falls back to `[cluster_name]`) | List of clusters that each get their own subnet |

Every resource name is built from the resolved prefix (`local.name` = `vnet_name` if set, else `cluster_name`) plus a fixed suffix, same pattern as AWS's `"${local.vpc_name}-<suffix>"`:

| Resource | Name |
|---|---|
| Resource Group | `<name>-rg` (or `var.resource_group_name` if set explicitly) |
| Virtual Network | `<name>-vnet` |
| Node subnet (per cluster) | `<name>-<cluster>-nodes` |
| Node NSG | `<name>-node-nsg` |
| Application Gateway subnet | `<name>-appgw` |
| Application Gateway NSG | `<name>-appgw-nsg` |
| NAT Gateway | `<name>-nat` |
| NAT Gateway Public IP | `<name>-nat-pip` |

## Why one subnet per cluster, not one per availability zone

Azure subnets are regional, not zonal — a VM in any zone can draw an IP from any subnet in the same region. AWS's `1-vpc` needs 3 subnets per cluster (one per AZ) because AWS subnets *are* zone-bound. Here, one subnet per cluster is enough. Zone spread for AKS nodes is configured on the node pool itself, in `2-aks` (`availability_zones`), not here — see that module's README for the pod-level `topologySpreadConstraints` needed to actually benefit from it.

## Known limitation: NAT Gateway is not zone-redundant with a single shared subnet

A single Azure NAT Gateway is pinned to one availability zone (or "no zone"). A subnet can only be associated with **one** NAT Gateway at a time, so additional NAT Gateways cannot be attached to the same subnet for redundancy. With the one-shared-subnet model this module uses, **outbound internet access is not zone-redundant by default** — if that NAT Gateway's zone goes down, every node in every zone loses outbound internet at once.

If zone-redundant egress is a hard requirement, two options (neither implemented in this module yet):

- Swap this module's NAT Gateway for a **Standard Load Balancer with outbound rules** — a single Standard LB resource can be deployed zone-redundant, unlike NAT Gateway.
- Revert to one subnet per zone (re-introducing the AWS-style subnet split this module avoids) with one NAT Gateway per zone.

This is an open decision, not implemented here. It is tracked as risk D-3 (single zonal NAT Gateway) in the threat model of the Azure CDD, "CDD: Pipeline Control Gateway on Azure: Architecture, Modules and Supported Topologies" (Confluence space PC). If you need zone-redundant egress, pick one of the two options above and apply it before relying on this module for production.

## BYO: reuse an existing VNet

**Skip this module** if you already have a VNet and subnets. Do not apply it; instead point the later modules at your resources:

```hcl
# 2-aks: where the nodes go
node_subnet_id      = "/subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<vnet>/subnets/<nodes>"
resource_group_name = "<rg that will hold the AKS cluster>"
location            = "eastus"

# 3-ingress/agic (out-of-cluster only): dedicated Application Gateway subnet
appgw_subnet_id     = "/subscriptions/<sub>/.../subnets/<appgw-subnet>"

# 4-dns-tls/private/4.1-private-dns-zone (out-of-cluster only)
vnet_id                 = "/subscriptions/<sub>/.../virtualNetworks/<vnet>"
dns_resource_group_name = "<rg for the private DNS zone>"
```

### What your existing network must have

| Requirement | Why |
|---|---|
| A node subnet with enough free IPs | AKS uses the Azure CNI plugin here, so pods draw IPs from the subnet |
| Outbound internet (NAT Gateway, Azure Firewall, or UDR) | Nodes and the gateway must reach New Relic and the container/Helm registries |
| For out-of-cluster: a dedicated subnet used only by Application Gateway (a /24 is recommended) | Azure does not allow other resources in it |
| The NSG on the Application Gateway subnet allows `GatewayManager` on 65200-65535 and `AzureLoadBalancer` | Application Gateway v2 management and probes |
| For out-of-cluster with two clusters: both node subnets reachable from each other and from the Application Gateway subnet | Senders must reach the gateway's private IP |
| The identity running Terraform can create role assignments on the subnets | Modules 2 and 3 grant Network Contributor on them (module 2: cluster identity; module 3: AGIC's identity, needed for `subnets/join/action`) |

If you keep using this module but already have your own egress, set `enable_nat_gateway = false`.

## Out-of-cluster (two clusters sharing one VNet)

```hcl
cluster_name       = "pcg-cluster"
vnet_name          = "pcg-shared"
node_subnet_names  = ["pcg-cluster", "apps-cluster"]
```

This creates `pcg-shared-vnet`, with `pcg-shared-pcg-cluster-nodes` (`10.0.1.0/24` by default) and `pcg-shared-apps-cluster-nodes` (`10.0.2.0/24` by default) sharing the same VNet and the same NAT Gateway — same pattern as AWS's `shared_cluster_names`.

## Application Gateway subnet (out-of-cluster topology only)

Set `create_appgw_subnet = true` only for the out-of-cluster topology, to reserve the dedicated, exclusive subnet Application Gateway requires — do this before provisioning AKS, since the address block has to be reserved up front. Leave it `false` (the default) for the intra-cluster topology: NGINX and Kong need no dedicated subnet.

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. Key outputs consumed downstream:

- `node_subnet_ids` — map of cluster name → subnet ID, consumed by `2-aks`
- `appgw_subnet_id` — consumed by `3-ingress/agic` (out-of-cluster topology only)
- `name` — the resolved naming prefix, for downstream modules that need to build matching resource names
- `vnet_id` / `vnet_name` / `resource_group_name` / `location` — consumed by every later module
