# Gateway Certificate Module (module 4.3)
# Creates a TLS certificate for the Pipeline Control gateway using
# cert-manager. Mirrors aws/4-dns-tls/cert-manager/4.3-pcg-certificate
# almost exactly -- the Certificate resource and its SAN list are pure
# cert-manager/Kubernetes, not cloud-specific. Skip this module if you
# already have certificates for the gateway (BYO).

locals {
  name                = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"

  # Legacy/BYO friendly FQDN -- kept for parity with the AWS module. Default
  # intra-cluster usage relies on the k8s Service DNS SANs below instead.
  pcg_fqdn = "${var.pcg_subdomain}.${var.internal_domain}"

  # Kong namespace falls back to nginx_namespace when unset.
  kong_ns = var.kong_namespace != "" ? var.kong_namespace : var.nginx_namespace

  # DNS names (SANs) covered by the certificate. Apps in-cluster hit the
  # gateway through NGINX (or Kong) via the standard k8s Service DNS name;
  # the cert must cover those names so TLS handshakes verify cleanly.
  dns_names = concat(
    [
      local.pcg_fqdn,
      var.pcg_subdomain,
      "pipeline-control-gateway",
      "pipeline-control-gateway.${var.pcg_namespace}",
      "pipeline-control-gateway.${var.pcg_namespace}.svc",
      "pipeline-control-gateway.${var.pcg_namespace}.svc.cluster.local",
      var.nginx_service_name,
      "${var.nginx_service_name}.${var.nginx_namespace}",
      "${var.nginx_service_name}.${var.nginx_namespace}.svc",
      "${var.nginx_service_name}.${var.nginx_namespace}.svc.cluster.local",
      var.kong_service_name,
      "${var.kong_service_name}.${local.kong_ns}",
      "${var.kong_service_name}.${local.kong_ns}.svc",
      "${var.kong_service_name}.${local.kong_ns}.svc.cluster.local",
    ],
    var.additional_dns_names
  )
}

data "azurerm_kubernetes_cluster" "selected" {
  name                = var.cluster_name
  resource_group_name = local.resource_group_name
}

# ─────────────────────────────────────────────────────────────────────────────
# Namespace (if not already created elsewhere)
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_namespace_v1" "pcg" {
  count = var.create_namespace ? 1 : 0

  metadata {
    name = var.pcg_namespace

    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/part-of"    = "pipeline-control-gateway"
    }
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# Gateway TLS Certificate
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_manifest" "pcg_certificate" {
  manifest = {
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata = {
      name      = var.certificate_name
      namespace = var.create_namespace ? kubernetes_namespace_v1.pcg[0].metadata[0].name : var.pcg_namespace
    }
    spec = {
      secretName  = var.secret_name
      duration    = var.certificate_duration
      renewBefore = var.certificate_renew_before
      commonName  = local.pcg_fqdn
      dnsNames    = local.dns_names
      issuerRef = {
        name  = var.issuer_name
        kind  = var.issuer_kind
        group = "cert-manager.io"
      }
    }
  }

  # Block until cert-manager reports the Certificate Ready=True. No fixed
  # sleep, no race -- the provider polls the cluster for this condition.
  wait {
    condition {
      type   = "Ready"
      status = "True"
    }
  }

  timeouts {
    create = "5m"
    update = "5m"
  }

  depends_on = [kubernetes_namespace_v1.pcg]
}

# ─────────────────────────────────────────────────────────────────────────────
# Export CA bundle (for apps to trust)
# ─────────────────────────────────────────────────────────────────────────────

# Reads the CA's PUBLIC certificate from the ConfigMap that trust-manager
# publishes (the Bundle in 4.2-cluster-issuer copies only tls.crt). Reading the
# CA Secret itself with a kubernetes_secret_v1 data source would put the root
# CA private key (tls.key) into Terraform state, and a shell script run during
# apply is a privilege-escalation risk, so neither is used.
data "kubernetes_config_map_v1" "ca_public_cert" {
  count = var.ca_secret_name != "" ? 1 : 0

  metadata {
    name      = var.ca_public_configmap_name
    namespace = var.ca_public_configmap_namespace
  }

  depends_on = [kubernetes_manifest.pcg_certificate]
}

# Secret (not ConfigMap) -- matches the out-of-cluster module's CA Secret
# pattern, so apps in either scenario use the same mount convention.
resource "kubernetes_secret_v1" "ca_bundle" {
  count = var.ca_secret_name != "" ? 1 : 0

  metadata {
    name      = "pcg-ca-bundle"
    namespace = var.create_namespace ? kubernetes_namespace_v1.pcg[0].metadata[0].name : var.pcg_namespace

    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/component"  = "ca-bundle"
    }
  }

  type = "Opaque"

  data = {
    "ca.crt"     = data.kubernetes_config_map_v1.ca_public_cert[0].data["ca.crt"]
    "pcg-ca.pem" = data.kubernetes_config_map_v1.ca_public_cert[0].data["ca.crt"]
  }
}
