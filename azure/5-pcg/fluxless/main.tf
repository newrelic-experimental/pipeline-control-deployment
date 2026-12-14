# Fluxless Gateway Install Module (module 5)
#
# Installs the Pipeline Control gateway in FLUXLESS mode: two Helm charts
# installed sequentially, no Flux, no cluster-admin RBAC. Mirrors
# aws/5-pcg/fluxless almost exactly -- the Helm charts themselves are
# identical across clouds (New Relic's own charts, pulled from the same
# https://helm-charts.newrelic.com repository); only the cluster lookup
# (this file) and provider wiring (providers.tf) differ.
#
# Equivalent CLI commands (this module runs them via Terraform):
#   helm upgrade --install agent-control-deployment newrelic/agent-control-deployment \
#     -n newrelic --values <agent_control_values_file>
#   helm upgrade --install newrelic-pcg newrelic/pipeline-control-gateway \
#     -n newrelic --values <pcg_values_file>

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
# Namespace -- usually already created by 4.3-pcg-certificate
# ─────────────────────────────────────────────────────────────────────────────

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
# Chart 1: Agent Control (agent-control-deployment) -- namespace-scoped,
# no cluster-admin. Fetches your fleet's configuration (sampling/filter
# rules) from New Relic.
# ─────────────────────────────────────────────────────────────────────────────

resource "helm_release" "agent_control" {
  name       = "agent-control-deployment"
  repository = "https://helm-charts.newrelic.com"
  chart      = "agent-control-deployment"
  version    = var.agent_control_chart_version != "" ? var.agent_control_chart_version : null
  namespace  = var.pcg_namespace

  create_namespace = false

  values = [file(var.agent_control_values_file)]

  timeout = 600
  wait    = true

  depends_on = [kubernetes_namespace_v1.pcg]
}

resource "time_sleep" "wait_for_agent_control" {
  depends_on      = [helm_release.agent_control]
  create_duration = var.agent_control_wait_duration
}

# ─────────────────────────────────────────────────────────────────────────────
# Chart 2: the gateway itself (pipeline-control-gateway). Deployment vs
# DaemonSet is controlled entirely by pcg_values_file -- no Terraform-level
# branching needed, same as the AWS module.
# ─────────────────────────────────────────────────────────────────────────────

resource "helm_release" "pcg" {
  name       = "newrelic-pcg"
  repository = "https://helm-charts.newrelic.com"
  chart      = "pipeline-control-gateway"
  version    = var.pcg_chart_version != "" ? var.pcg_chart_version : null
  namespace  = var.pcg_namespace

  create_namespace = false

  values = [file(var.pcg_values_file)]

  timeout = 600
  wait    = true

  depends_on = [time_sleep.wait_for_agent_control]
}

# Brief wait so the gateway's Service is registered before downstream
# consumers (azure/3-ingress/nginx) reference it.
resource "time_sleep" "wait_for_pcg" {
  depends_on      = [helm_release.pcg]
  create_duration = var.pcg_wait_duration
}

# ─────────────────────────────────────────────────────────────────────────────
# Out-of-cluster only -- the Ingress object AGIC (azure/3-ingress/agic)
# watches. Hand-written here, same reasoning as AWS's hand-written ALB
# Ingress: the real public chart ships no ingress logic of its own (see
# azure/3-ingress/agic's README for how this was verified).
# ─────────────────────────────────────────────────────────────────────────────

resource "kubernetes_ingress_v1" "pcg_agic" {
  count = var.create_agic_ingress ? 1 : 0

  metadata {
    name      = "pcg-agic"
    namespace = var.pcg_namespace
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

  # Note: gRPC (gateway:4317) is NOT included -- AGIC/Application Gateway
  # gRPC support needs separate backend settings, deferred, same note as
  # the AWS repo's ALB Ingress.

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
