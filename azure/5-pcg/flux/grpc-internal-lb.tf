# Out-of-cluster only -- optional OTLP gRPC path that bypasses Application Gateway.
#
# Application Gateway cannot carry gRPC: without HTTP/2 it refuses the TLS
# handshake ("no application protocol"); with HTTP/2 enabled it answers 501
# (verified on the live gateway). This adds an Azure *internal* (layer 4)
# load balancer straight to the gateway pods on 4317, plus a private DNS
# record, so senders in the apps cluster can use gRPC at
# <grpc_hostname>:4317. TCP passes through untouched, so HTTP/2 is not an issue.
#
# Plaintext: this path has no TLS (same as NGINX's 4317, see the intra-cluster
# docs). Traffic stays inside the VNet. The HTTP/TLS path through Application
# Gateway is unchanged.

data "kubernetes_service_v1" "pcg_gateway" {
  count = var.create_grpc_internal_lb ? 1 : 0

  metadata {
    name      = var.grpc_target_service_name
    namespace = var.create_pcg_namespace ? kubernetes_namespace_v1.pcg[0].metadata[0].name : var.pcg_namespace
  }

  depends_on = [time_sleep.wait_for_pcg]
}

resource "kubernetes_service_v1" "pcg_grpc_internal" {
  count = var.create_grpc_internal_lb ? 1 : 0

  metadata {
    name      = "pcg-grpc-internal"
    namespace = var.create_pcg_namespace ? kubernetes_namespace_v1.pcg[0].metadata[0].name : var.pcg_namespace
    labels    = local.common_labels

    annotations = merge(
      { "service.beta.kubernetes.io/azure-load-balancer-internal" = "true" },
      var.grpc_lb_subnet_name != "" ? { "service.beta.kubernetes.io/azure-load-balancer-internal-subnet" = var.grpc_lb_subnet_name } : {}
    )
  }

  spec {
    type     = "LoadBalancer"
    selector = data.kubernetes_service_v1.pcg_gateway[0].spec[0].selector

    port {
      name        = "otlp-grpc"
      port        = 4317
      target_port = 4317
      protocol    = "TCP"
    }
  }

  # Wait for Azure to assign the private IP; the DNS record below needs it.
  wait_for_load_balancer = true
}

resource "azurerm_private_dns_a_record" "pcg_grpc" {
  count = var.create_grpc_internal_lb && var.create_private_dns_record ? 1 : 0

  name                = trimsuffix(var.grpc_hostname, ".${var.private_dns_zone_name}")
  zone_name           = var.private_dns_zone_name
  resource_group_name = var.private_dns_zone_resource_group_name != "" ? var.private_dns_zone_resource_group_name : local.resource_group_name
  ttl                 = 300
  records             = [kubernetes_service_v1.pcg_grpc_internal[0].status[0].load_balancer[0].ingress[0].ip]

  lifecycle {
    precondition {
      condition     = endswith(var.grpc_hostname, ".${var.private_dns_zone_name}")
      error_message = "grpc_hostname must be inside private_dns_zone_name."
    }
  }
}
