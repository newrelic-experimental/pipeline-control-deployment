# private/ — out-of-cluster (private DNS + private CA)

Private DNS + private CA for the out-of-cluster gateway deployment. Everything internal: no public DNS, no public trust.

No cloud CA service is used, so unlike AWS there is **no flat monthly CA charge**.

## Two submodules — apply in order

### `4.1-private-dns-zone/`
- Creates an Azure Private DNS zone (default `internal.newrelic`)
- Links it to the shared VNet where both clusters live (plus optional `additional_vnet_ids`)
- The zone is empty at creation. The A-record for `pcg.<zone>` is added by `5-pcg/flux/` or `5-pcg/fluxless/`, pointing at the Application Gateway's static private IP

### `4.2-out-of-cluster-tls/`
- `ca_source = "terraform"` (default): generates a root CA and a server cert for the gateway hostname, or signs with your CA (`ca_cert_pem` + `ca_private_key_pem`)
- `ca_source = "cert-manager"`: reads the public root cert from the gateway cluster and publishes it only
- Uses two `kubernetes` provider aliases to write:
  - `pcg-agic-tls-secret` (cert + key + chain) → pcg-cluster's `newrelic` namespace (Terraform-CA mode only)
  - `pcg-ca-bundle` (CA cert only) → apps-cluster's `default` namespace

## Apply order

```bash
cd 4.1-private-dns-zone   && terraform init && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars
cd ../4.2-out-of-cluster-tls && terraform init && terraform apply -var-file=../../../out-of-cluster-pcg.tfvars
```

## Verify

Both halves of the trust story:

```bash
export CTX_PCG=pcg-cluster
export CTX_APPS=apps-cluster

kubectl --context $CTX_PCG  -n newrelic get secret pcg-agic-tls-secret -o jsonpath='{.data.tls\.crt}' | base64 -d > /tmp/server.crt
kubectl --context $CTX_APPS -n default  get secret pcg-ca-bundle       -o jsonpath='{.data.ca\.crt}'  | base64 -d > /tmp/ca.crt
openssl verify -CAfile /tmp/ca.crt /tmp/server.crt
# /tmp/server.crt: OK
```

## BYO

- **Existing private zone:** skip `4.1-private-dns-zone/`. Set `private_dns_zone_name` and `private_dns_zone_resource_group_name` in the `5-pcg/*` tfvars.
- **Existing CA:** apply `4.2-out-of-cluster-tls/` with `ca_cert_pem` + `ca_private_key_pem`. The module signs the server cert with your CA.
- **Existing certificates:** skip `4.2` and create both Secrets yourself (see its README).

## Destroy order (cert-manager mode)

In `ca_source = "cert-manager"` mode destroy `4.2-out-of-cluster-tls` **before** cert-manager. It reads the CA at plan time, so with the CA gone the destroy plan fails (workaround: `-refresh=false`).
