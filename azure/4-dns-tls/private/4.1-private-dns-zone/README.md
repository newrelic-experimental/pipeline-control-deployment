# 4.1-private-dns-zone

Creates a private DNS zone linked to the shared VNet. Azure equivalent of [`aws/4-dns-tls/private/4.1-route53-private-zone`](../../../../aws/4-dns-tls/private/4.1-route53-private-zone/). Used by the **out-of-cluster** topology only; the intra-cluster path uses `cert-manager/` instead.

## Apply order

After `1-network` and `2-aks` (both clusters), before `4.2-out-of-cluster-tls` and `5-pcg`.

```bash
terraform init
terraform apply -var-file=../../../out-of-cluster-pcg.tfvars
```

## What it does

- `azurerm_private_dns_zone` (default `internal.newrelic`).
- A VNet link to the shared VNet, so both clusters resolve the zone.
- Optional links for `additional_vnet_ids` (clusters in different VNets).

The Route53 module embeds the VPC association in the zone; Azure uses separate link resources.

## BYO

**Existing VNet (apply this module):** set `vnet_id` to the full resource ID of your VNet instead of relying on module 1's `<name>-vnet` naming, and `dns_resource_group_name` to the group where the zone should be created.

```hcl
vnet_id                 = "/subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<vnet>"
dns_resource_group_name = "<rg>"
```

**Existing Private DNS zone (skip this module):** do not apply it. In `5-pcg/*` tfvars set:

```hcl
private_dns_zone_name                = "corp.example.internal"
private_dns_zone_resource_group_name = "<zone's resource group>"
pcg_hostname                         = "pcg.corp.example.internal"   # must sit inside the zone
create_private_dns_record            = true
```

Your zone must be linked to the VNet (or VNets) in which **both** the gateway and its senders resolve DNS. Use `additional_vnet_ids` when applying this module if the clusters live in different VNets.

## Verify

```bash
az network private-dns zone show -g <rg> -n internal.newrelic --query "{name:name, links:numberOfVirtualNetworkLinks}" -o table
az network private-dns link vnet list -g <rg> -z internal.newrelic -o table
# after 5-pcg: the A record
az network private-dns record-set a list -g <rg> -z internal.newrelic -o table
```

From a pod in the apps cluster: `nslookup pcg.internal.newrelic` returns the Application Gateway's private IP.

## Cleanup

```bash
terraform destroy -var-file=../../../out-of-cluster-pcg.tfvars
```

Destroy `5-pcg` first: it owns the A record(s) inside the zone.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Could not resolve host` from the apps cluster | The zone is not linked to the apps cluster's VNet, or the record does not exist yet | Check the VNet links; set `additional_vnet_ids` when clusters are in different VNets; wait a minute after `5-pcg` |
| Zone created in an unexpected resource group | `dns_resource_group_name` unset | It defaults to the network resource group |

## Outputs

`zone_id`, `zone_name`, `dns_resource_group_name`, `primary_vnet_id`, `example_pcg_hostname` (`pcg.<zone_name>`). The A-record itself is created in module 5, pointing at the Application Gateway's static private IP.
