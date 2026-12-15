# cert-manager Cluster Issuer + Internal CA (module 4.2)
#
# Creates the three cert-manager custom resources that bootstrap the
# internal CA -- identical in spirit (and almost byte-for-byte) to
# aws/4-dns-tls/cert-manager/4.2-cluster-issuer, since these are pure
# cert-manager resources with no cloud-specific fields at all:
#   1. selfsigned-issuer ClusterIssuer  -- the trust anchor used to sign our CA
#   2. internal-ca Certificate          -- the CA cert itself, signed by (1)
#   3. internal-ca-issuer ClusterIssuer -- the CA issuer, referencing (2)'s Secret
#
# Why this is a separate module from 4.1-installer: kubernetes_manifest
# resolves a resource's schema at PLAN time, so it cannot create a custom
# resource whose CRD doesn't exist yet. 4.1-installer's Helm chart creates
# the cert-manager CRDs at APPLY time, so anything in the same apply that
# references those CRDs would fail at plan. Applying 4.1 first, then this
# module second, avoids that entirely.

locals {
  name                = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"

  # cert-manager generates the root unless it is being restored from the Key
  # Vault backup (see ../4.4-root-ca-backup), in which case the Secret already
  # exists and only the ClusterIssuer is needed.
  create_root = var.create_internal_ca && var.create_root_certificate
}

data "azurerm_kubernetes_cluster" "selected" {
  name                = var.cluster_name
  resource_group_name = local.resource_group_name
}

# ─────────────────────────────────────────────────────────────────────────────
# Self-Signed ClusterIssuer (bootstrap only -- nothing else ever trusts this
# directly, apps trust the CA that comes after it)
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_manifest" "selfsigned_issuer" {
  count = local.create_root ? 1 : 0

  manifest = {
    apiVersion = "cert-manager.io/v1"
    kind       = "ClusterIssuer"
    metadata = {
      name = "selfsigned-issuer"
    }
    spec = {
      selfSigned = {}
    }
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# Internal CA Certificate -- valid for 10 years, auto-renewed 30 days before
# expiry. Private key stays as a K8s Secret in the cert-manager namespace.
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_manifest" "internal_ca_certificate" {
  count = local.create_root ? 1 : 0

  manifest = {
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata = {
      name      = var.ca_name
      namespace = var.namespace
    }
    spec = {
      isCA        = true
      commonName  = var.ca_common_name
      secretName  = var.ca_secret_name
      duration    = "87600h"
      renewBefore = "720h"
      privateKey = {
        algorithm = "ECDSA"
        size      = 256
      }
      issuerRef = {
        name  = "selfsigned-issuer"
        kind  = "ClusterIssuer"
        group = "cert-manager.io"
      }
    }
  }

  depends_on = [kubernetes_manifest.selfsigned_issuer]
}

# ─────────────────────────────────────────────────────────────────────────────
# Internal CA ClusterIssuer -- the real, reusable issuer. Downstream
# Certificate resources (4.3-pcg-certificate) sign against this one.
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_manifest" "internal_ca_issuer" {
  count = var.create_internal_ca ? 1 : 0

  manifest = {
    apiVersion = "cert-manager.io/v1"
    kind       = "ClusterIssuer"
    metadata = {
      name = var.issuer_name
    }
    spec = {
      ca = {
        secretName = var.ca_secret_name
      }
    }
  }

  # internal_ca_certificate has count 0 when the root is restored from backup;
  # depends_on on a zero-count resource is fine.
  depends_on = [kubernetes_manifest.internal_ca_certificate]
}

# ─────────────────────────────────────────────────────────────────────────────
# Public CA bundle (trust-manager Bundle)
#
# Copies ONLY the CA Secret's tls.crt (the public certificate) into a
# ConfigMap in the trust namespace. Consumers (4.3-pcg-certificate and
# private/4.2-out-of-cluster-tls with ca_source = "cert-manager") read that
# ConfigMap with a native data source. A kubernetes_secret_v1 data source would
# put the whole Secret, including the root CA private key (tls.key), into
# Terraform state; a ConfigMap never holds the key.
#
# Needs trust-manager (installed by 4.1-installer). The Bundle can only read a
# Secret from trust-manager's trust namespace, which is var.namespace here.
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_manifest" "ca_public_bundle" {
  count = var.publish_ca_public_bundle ? 1 : 0

  manifest = {
    apiVersion = "trust.cert-manager.io/v1alpha1"
    kind       = "Bundle"
    metadata = {
      # trust-manager names the target ConfigMap after the Bundle.
      name = var.ca_public_configmap_name
    }
    spec = {
      sources = [{
        secret = {
          name = var.ca_secret_name
          key  = "tls.crt"
        }
      }]
      target = {
        configMap = {
          key = "ca.crt"
        }
        # Only the cert-manager namespace; consumers read it from there.
        namespaceSelector = {
          matchLabels = {
            "kubernetes.io/metadata.name" = var.namespace
          }
        }
      }
    }
  }

  # Block until trust-manager reports the Bundle synced, so a later plan can
  # read the ConfigMap.
  wait {
    condition {
      type   = "Synced"
      status = "True"
    }
  }

  timeouts {
    create = "5m"
    update = "5m"
  }

  depends_on = [kubernetes_manifest.internal_ca_issuer]
}
