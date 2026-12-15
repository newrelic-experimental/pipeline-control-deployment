# cert-manager Installer Module (module 4.1)
# Installs cert-manager (Helm chart, which includes the CRDs). The three
# cert-manager custom resources that bootstrap the internal CA -- the
# selfsigned-issuer, the CA Certificate, and the CA ClusterIssuer -- live in
# the sibling 4.2-cluster-issuer module and are applied AFTER this one, so
# the CRDs exist by the time they need planning. Identical reasoning to
# aws/4-dns-tls/cert-manager/4.1-installer -- cert-manager itself doesn't
# know or care what cloud it's running on.
#
# Also installs trust-manager (cert-manager's trust distribution add-on). It
# copies ONLY the root CA's public certificate into a ConfigMap, so later
# modules can read the CA cert with a plain kubernetes_config_map_v1 data source
# instead of a shell script, and without the CA private key reaching Terraform
# state. See 4.2-cluster-issuer (the Bundle) and 4.3 / private 4.2 (the readers).
#
# Skip this module if you already have cert-manager installed (BYO).

locals {
  name                = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"
}

data "azurerm_kubernetes_cluster" "selected" {
  name                = var.cluster_name
  resource_group_name = local.resource_group_name
}

resource "kubernetes_namespace_v1" "cert_manager" {
  count = var.create_namespace ? 1 : 0

  metadata {
    name = var.namespace

    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/name"       = "cert-manager"
    }
  }
}

resource "helm_release" "cert_manager" {
  name       = "cert-manager"
  repository = "https://charts.jetstack.io"
  chart      = "cert-manager"
  namespace  = var.create_namespace ? kubernetes_namespace_v1.cert_manager[0].metadata[0].name : var.namespace
  version    = var.cert_manager_version

  set {
    name  = "installCRDs"
    value = "true"
  }

  set {
    name  = "webhook.timeoutSeconds"
    value = "30"
  }

  timeout = 600
  wait    = true

  depends_on = [kubernetes_namespace_v1.cert_manager]
}

# trust-manager must live in cert-manager's namespace: a Bundle can only read
# Secrets from the trust namespace, and the root CA Secret is created there.
# Its webhook certificate is issued by cert-manager, hence the dependency.
resource "helm_release" "trust_manager" {
  count = var.install_trust_manager ? 1 : 0

  name       = "trust-manager"
  repository = "https://charts.jetstack.io"
  chart      = "trust-manager"
  namespace  = var.create_namespace ? kubernetes_namespace_v1.cert_manager[0].metadata[0].name : var.namespace
  version    = var.trust_manager_version

  set {
    name  = "app.trust.namespace"
    value = var.namespace
  }

  timeout = 600
  wait    = true

  depends_on = [helm_release.cert_manager]
}

# Wait for cert-manager's (and trust-manager's) webhook to be ready before
# 4.2-cluster-issuer tries to create custom resources against them.
resource "time_sleep" "wait_for_cert_manager" {
  depends_on      = [helm_release.cert_manager, helm_release.trust_manager]
  create_duration = "30s"
}
