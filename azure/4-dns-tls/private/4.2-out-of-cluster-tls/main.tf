# Out-of-Cluster TLS Module (module 4.2)
# Azure equivalent of aws/4-dns-tls/private/4.2-out-of-cluster-tls.
#
# Generates a self-signed root CA and a server certificate for pcg_hostname
# with Terraform's tls provider, then writes:
#   - server cert + key (kubernetes.io/tls)  -> pcg cluster, gateway namespace
#   - CA bundle only (Opaque)                -> apps cluster
#
# Differences from AWS:
#   - No ACM-PCA: the tls provider replaces the Private CA (no ongoing cost).
#   - No cert-store import: AGIC reads TLS from the Ingress's spec.tls
#     secretName, whereas ALB only accepts an ACM ARN.
#   - Not cert-manager: it runs in a single cluster and cannot write Secrets
#     into the second one.

locals {
  name                     = var.vnet_name != "" ? var.vnet_name : var.pcg_cluster_name
  pcg_resource_group_name  = var.pcg_resource_group_name != "" ? var.pcg_resource_group_name : "${local.name}-rg"
  apps_resource_group_name = var.apps_resource_group_name != "" ? var.apps_resource_group_name : local.pcg_resource_group_name

  # ca_source = "terraform":    BYO CA (ca_cert_pem + ca_private_key_pem) or the generated one below.
  # ca_source = "cert-manager": the CA and server cert live in the pcg cluster
  #   (modules 4.2-cluster-issuer / 4.3); this module only publishes the CA's
  #   PUBLIC cert to the apps cluster and never holds any private key.
  terraform_ca = var.ca_source == "terraform"
  generate_ca  = local.terraform_ca && var.ca_cert_pem == ""
  ca_cert_pem  = !local.terraform_ca ? data.kubernetes_config_map_v1.cert_manager_ca[0].data["ca.crt"] : (local.generate_ca ? tls_self_signed_cert.ca[0].cert_pem : var.ca_cert_pem)
  ca_key_pem   = local.generate_ca ? tls_private_key.ca[0].private_key_pem : var.ca_private_key_pem
}

# The server cert resources gained a count for ca_source; keep existing state.
moved {
  from = tls_private_key.server
  to   = tls_private_key.server[0]
}

moved {
  from = tls_cert_request.server
  to   = tls_cert_request.server[0]
}

moved {
  from = tls_locally_signed_cert.server
  to   = tls_locally_signed_cert.server[0]
}

moved {
  from = kubernetes_secret_v1.pcg_tls
  to   = kubernetes_secret_v1.pcg_tls[0]
}

# The CA resources gained a count for the BYO option; keep existing state.
moved {
  from = tls_private_key.ca
  to   = tls_private_key.ca[0]
}

moved {
  from = tls_self_signed_cert.ca
  to   = tls_self_signed_cert.ca[0]
}

data "azurerm_kubernetes_cluster" "pcg" {
  name                = var.pcg_cluster_name
  resource_group_name = local.pcg_resource_group_name
}

data "azurerm_kubernetes_cluster" "apps" {
  name                = var.apps_cluster_name
  resource_group_name = local.apps_resource_group_name
}

# ca_source = "cert-manager": read the root CA's PUBLIC cert from the ConfigMap
# that trust-manager publishes in the pcg cluster (the Bundle in
# cert-manager/4.2-cluster-issuer copies only tls.crt). A kubernetes_secret_v1
# data source on the CA Secret would put the CA private key in Terraform state,
# and a script run during apply is a privilege-escalation risk, so neither is used.
data "kubernetes_config_map_v1" "cert_manager_ca" {
  provider = kubernetes.pcg
  count    = local.terraform_ca ? 0 : 1

  metadata {
    name      = var.cert_manager_ca_configmap_name
    namespace = var.cert_manager_ca_configmap_namespace
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# Root CA
# ─────────────────────────────────────────────────────────────────────────────

resource "tls_private_key" "ca" {
  count = local.generate_ca ? 1 : 0

  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "tls_self_signed_cert" "ca" {
  count = local.generate_ca ? 1 : 0

  private_key_pem = tls_private_key.ca[0].private_key_pem

  subject {
    common_name  = "Pipeline Control Gateway Private CA"
    organization = "New Relic Pipeline Control"
  }

  is_ca_certificate     = true
  validity_period_hours = var.ca_validity_years * 365 * 24

  allowed_uses = ["cert_signing", "crl_signing"]
}

# ─────────────────────────────────────────────────────────────────────────────
# Server certificate
# ─────────────────────────────────────────────────────────────────────────────

resource "tls_private_key" "server" {
  count = local.terraform_ca ? 1 : 0

  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_cert_request" "server" {
  count = local.terraform_ca ? 1 : 0

  private_key_pem = tls_private_key.server[0].private_key_pem
  dns_names       = [var.pcg_hostname]

  subject {
    common_name  = var.pcg_hostname
    organization = "New Relic Pipeline Control"
  }
}

resource "tls_locally_signed_cert" "server" {
  count = local.terraform_ca ? 1 : 0

  cert_request_pem   = tls_cert_request.server[0].cert_request_pem
  ca_private_key_pem = local.ca_key_pem
  ca_cert_pem        = local.ca_cert_pem

  validity_period_hours = var.cert_validity_days * 24

  allowed_uses = ["digital_signature", "key_encipherment", "server_auth"]

  lifecycle {
    precondition {
      condition     = (var.ca_cert_pem == "") == (var.ca_private_key_pem == "")
      error_message = "Set ca_cert_pem and ca_private_key_pem together, or leave both empty to generate a CA."
    }
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# pcg cluster: server cert + key
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_namespace_v1" "pcg" {
  provider = kubernetes.pcg
  count    = local.terraform_ca && var.create_pcg_namespace ? 1 : 0

  metadata {
    name = var.pcg_namespace
  }
}

resource "kubernetes_secret_v1" "pcg_tls" {
  provider = kubernetes.pcg
  count    = local.terraform_ca ? 1 : 0

  metadata {
    name      = var.pcg_tls_secret_name
    namespace = var.create_pcg_namespace ? kubernetes_namespace_v1.pcg[0].metadata[0].name : var.pcg_namespace
  }

  type = "kubernetes.io/tls"

  data = {
    "tls.crt" = "${tls_locally_signed_cert.server[0].cert_pem}${local.ca_cert_pem}"
    "tls.key" = tls_private_key.server[0].private_key_pem
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# apps cluster: CA bundle only
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_namespace_v1" "apps" {
  provider = kubernetes.apps
  count    = var.create_apps_namespace ? 1 : 0

  metadata {
    name = var.apps_namespace
  }
}

resource "kubernetes_secret_v1" "apps_ca_bundle" {
  provider = kubernetes.apps

  metadata {
    name      = var.apps_ca_bundle_secret_name
    namespace = var.create_apps_namespace ? kubernetes_namespace_v1.apps[0].metadata[0].name : var.apps_namespace
  }

  type = "Opaque"

  data = {
    "ca.crt"     = local.ca_cert_pem
    "pcg-ca.pem" = local.ca_cert_pem
  }
}
