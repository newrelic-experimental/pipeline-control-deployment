# 4.4-root-ca-backup/

**Optional.** Backs up cert-manager's root CA to Azure Key Vault so it survives a rebuild of the gateway cluster. Skip this module and everything else still works; you only lose the ability to keep the same root after the cluster is recreated.

## Why it exists

`4.2-cluster-issuer` makes cert-manager generate the root CA inside the gateway cluster. The root's private key lives only in the Secret `cert-manager/internal-ca-secret`. If that cluster is deleted or rebuilt, cert-manager creates a **new** root, and every client that trusted the old one (the apps cluster's `pcg-ca-bundle`) stops trusting the gateway until the new public cert is copied over.

This module keeps a copy of the root in Key Vault. After a rebuild you restore it, and the root, and therefore the apps cluster's trust, stays the same.

## The key never touches Terraform

Terraform here creates only an **empty** Key Vault and the RBAC for the people who run the scripts. The CA's private key is copied by two scripts, straight between the cluster and the vault:

| Direction | Script |
|---|---|
| cluster → Key Vault | `scripts/backup-root-ca.sh` |
| Key Vault → cluster | `scripts/restore-root-ca.sh` |

So the key is never in Terraform state, plan output, or version control.

## What Key Vault does and does not give you

- **Gives you:** durability (the root outlives the cluster), access control (Azure RBAC), and an audit trail of who read it.
- **Does not give you:** secrecy from a cluster admin. While the cluster is running, the key is an ordinary Kubernetes Secret, and anyone who can read Secrets in the `cert-manager` namespace can read it. Restricting that RBAC is the way to limit exposure.

The backup is a point-in-time copy and is not live-synced. The root is valid for 10 years and does not change on leaf renewals, so one backup after `4.2-cluster-issuer` is applied is normally enough. Back up again if you rotate the root.

## Apply order

1. `4.1-installer`, `4.2-cluster-issuer` (default settings), `4.3-pcg-certificate` as usual.
2. Apply this module to create the vault:

   ```bash
   terraform init
   terraform apply
   ```

3. Take the backup (the exact command is in the `backup_command` output):

   ```bash
   ./scripts/backup-root-ca.sh --cluster pcg-cluster --resource-group pcg-shared-rg --vault <vault_name>
   ```

   It refuses to back up anything that is not a CA certificate, or a key that does not match the certificate.

## Restoring after a cluster rebuild

Do this on the **new** cluster, after `4.1-installer` and **before** applying `4.2-cluster-issuer`:

1. Recreate the root Secret from the vault (the `restore_command` output has the exact command):

   ```bash
   ./scripts/restore-root-ca.sh --cluster pcg-cluster --resource-group pcg-shared-rg --vault <vault_name>
   ```

   It will not overwrite an existing `internal-ca-secret`.

2. Apply `4.2-cluster-issuer` with the restore switch so cert-manager does not generate a new root:

   ```hcl
   create_root_certificate = false
   ```

   Only the `internal-ca-issuer` ClusterIssuer is created, pointing at the restored Secret.

3. Apply `4.3-pcg-certificate`. cert-manager issues a fresh leaf from the restored root. The apps cluster's `pcg-ca-bundle` is unchanged and still valid.

## Prerequisites

`az` (logged in), `kubectl`, `openssl`. The identity running Terraform is granted **Key Vault Secrets Officer** on the vault automatically; add other operators with `operator_object_ids`.

## Notes

- The vault has **soft-delete** (90 days) and **purge protection** on by default, because it can hold the only surviving copy of the root. After a `terraform destroy`, the vault name stays reserved. Change `vault_name_suffix` to reuse the module.
- The backup is stored as a single Key Vault *secret* (`pcg-root-ca`, content type `application/x-pem-file`) holding the certificate and key PEM, not as a Key Vault *certificate*. cert-manager writes EC keys in a format Key Vault's certificate import may reject.
- Key Vault is reachable over its public endpoint, protected by RBAC. Add a private endpoint if your policy requires it.

## Inputs / Outputs

See `variables.tf` / `outputs.tf`.
