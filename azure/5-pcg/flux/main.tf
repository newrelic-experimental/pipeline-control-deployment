# Flux Gateway Install Module (module 5, Flux mode)
# Deploys the Pipeline Control gateway using Agent Control Bootstrap. Mirrors
# aws/5-pcg/flux almost exactly -- the agent-control-bootstrap chart itself
# is identical across clouds (same repository, same chart, same pinned
# version); only the cluster lookup (this file) and provider wiring
# (providers.tf) differ.
#
# Flux mode installs ONE chart. That chart's job: install Flux inside the
# cluster, and hand it your fleet's configuration. From that point on, Flux
# -- not Terraform -- creates and manages the actual gateway Deployment and
# Service. Terraform's job stops at "install the bootstrapper"; this is why
# only ONE values.yaml is needed here, unlike Fluxless's two.

locals {
  name                = var.vnet_name != "" ? var.vnet_name : var.cluster_name
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : "${local.name}-rg"

  common_labels = {
    "app.kubernetes.io/managed-by" = "terraform"
    "app.kubernetes.io/part-of"    = "pipeline-control-gateway"
  }
}

data "azurerm_kubernetes_cluster" "selected" {
  name                = var.cluster_name
  resource_group_name = local.resource_group_name
}

# ─────────────────────────────────────────────────────────────────────────────
# Namespaces
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_namespace_v1" "agent_control" {
  count = var.create_agent_control_namespace ? 1 : 0

  metadata {
    name = var.agent_control_namespace
    labels = merge(local.common_labels, {
      name = var.agent_control_namespace
    })
  }
}

# NOTE: the gateway namespace ('newrelic') is owned by 4.3-pcg-certificate --
# it creates the namespace so it can put the TLS Secret there. This module
# intentionally does NOT create it by default.
resource "kubernetes_namespace_v1" "pcg" {
  count = var.create_pcg_namespace ? 1 : 0

  metadata {
    name = var.pcg_namespace
    labels = merge(local.common_labels, {
      name = var.pcg_namespace
    })
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# Agent Control Bootstrap (deploys the gateway via Flux)
# ─────────────────────────────────────────────────────────────────────────────

resource "helm_release" "agent_control_bootstrap" {
  name       = "agent-control-bootstrap"
  repository = "https://helm-charts.newrelic.com"
  chart      = "agent-control-bootstrap"
  version    = var.agent_control_bootstrap_chart_version != "" ? var.agent_control_bootstrap_chart_version : null
  namespace  = var.create_agent_control_namespace ? kubernetes_namespace_v1.agent_control[0].metadata[0].name : var.agent_control_namespace

  values = [file(var.pcg_values_file)]

  timeout = 600
  wait    = true

  depends_on = [
    kubernetes_namespace_v1.agent_control,
    kubernetes_namespace_v1.pcg
  ]
}

# Wait for Flux to deploy the gateway. Longer than Fluxless's wait, since
# this module only confirms agent-control-bootstrap itself is ready -- Flux
# then reconciles the real gateway release asynchronously, outside
# Terraform's visibility.
resource "time_sleep" "wait_for_pcg" {
  depends_on      = [helm_release.agent_control_bootstrap]
  create_duration = var.pcg_wait_duration
}

# Note: pcg-ca-bundle Secret is created by 4.3-pcg-certificate (it owns the
# CA secret). Apps mount that Secret from the 'newrelic' namespace.

# ─────────────────────────────────────────────────────────────────────────────
# Out-of-cluster only -- the Ingress object AGIC (azure/3-ingress/agic)
# watches. Hand-written here, same reasoning as the Fluxless module and the
# AWS repo's hand-written ALB Ingress: the real public chart ships no
# ingress logic of its own.
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_ingress_v1" "pcg_agic" {
  count = var.create_agic_ingress ? 1 : 0

  metadata {
    name      = "pcg-agic"
    namespace = var.create_pcg_namespace ? kubernetes_namespace_v1.pcg[0].metadata[0].name : var.pcg_namespace
    labels    = local.common_labels

    # Application Gateway (AGIC) annotations by default; for a BYO ingress
    # controller set ingress_class_name and override with
    # ingress_annotations (replaces these entirely when non-empty).
    annotations = length(var.ingress_annotations) > 0 ? var.ingress_annotations : {
      "appgw.ingress.kubernetes.io/backend-protocol" = "http"
      "appgw.ingress.kubernetes.io/ssl-redirect"     = "true"
    }
  }

  spec {
    ingress_class_name = var.ingress_class_name

    # TLS terminates at Application Gateway; AGIC reads the cert straight from
    # this Secret (written by 4-dns-tls/private/4.2-out-of-cluster-tls).
    # Backend traffic to the gateway pods stays plain HTTP, same as AWS's ALB.
    tls {
      secret_name = var.pcg_agic_tls_secret_name
      hosts       = [var.pcg_hostname]
    }

    rule {
      host = var.pcg_hostname

      http {
        path {
          path      = "/v1/traces"
          path_type = "Prefix"
          backend {
            service {
              name = var.pcg_service_name
              port { number = var.pcg_otlp_http_port }
            }
          }
        }
        path {
          path      = "/v1/metrics"
          path_type = "Prefix"
          backend {
            service {
              name = var.pcg_service_name
              port { number = var.pcg_otlp_http_port }
            }
          }
        }
        path {
          path      = "/v1/logs"
          path_type = "Prefix"
          backend {
            service {
              name = var.pcg_service_name
              port { number = var.pcg_otlp_http_port }
            }
          }
        }
        path {
          path      = "/metric/v1"
          path_type = "Prefix"
          backend {
            service {
              name = var.pcg_service_name
              port { number = var.pcg_nr_receiver_port }
            }
          }
        }
        path {
          path      = "/v1/accounts/events"
          path_type = "Prefix"
          backend {
            service {
              name = var.pcg_service_name
              port { number = var.pcg_nr_receiver_port }
            }
          }
        }
        path {
          path      = "/agent_listener"
          path_type = "Prefix"
          backend {
            service {
              name = var.pcg_service_name
              port { number = var.pcg_nr_receiver_port }
            }
          }
        }
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = var.pcg_service_name
              port { number = var.pcg_nr_receiver_port }
            }
          }
        }
      }
    }
  }

  depends_on = [time_sleep.wait_for_pcg]
}

# Private DNS A-record pointing the gateway hostname at Application Gateway's
# static private IP. Unlike AWS's ALB (hostname only known after async
# provisioning, hence time_sleep + readback), this IP is set at apply time in
# module 3, so the record can be created immediately.
resource "azurerm_private_dns_a_record" "pcg" {
  count = var.create_private_dns_record ? 1 : 0

  # Record name relative to the zone, e.g. "pcg" for pcg.internal.newrelic.
  name                = trimsuffix(var.pcg_hostname, ".${var.private_dns_zone_name}")
  zone_name           = var.private_dns_zone_name
  resource_group_name = var.private_dns_zone_resource_group_name != "" ? var.private_dns_zone_resource_group_name : local.resource_group_name
  ttl                 = 300
  records             = [var.appgw_private_ip]

  lifecycle {
    precondition {
      condition     = endswith(var.pcg_hostname, ".${var.private_dns_zone_name}")
      error_message = "pcg_hostname must be inside private_dns_zone_name."
    }
  }
}
