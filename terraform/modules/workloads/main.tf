locals {
  apps = {
    "app-a" = {
      extra_env = {
        GREETING  = "hello from app-a"
        APP_B_URL = "http://app-b.app-b.svc.cluster.local"
      }
    }
    "app-b" = {
      extra_env = {
        CATALOG_NAME = "demo-catalog"
      }
    }
  }
}

resource "kubernetes_namespace_v1" "app" {
  for_each = local.apps

  metadata {
    name = each.key
    labels = {
      app = each.key
    }
  }
}

# Kubernetes service account mapped to a Google service account (Workload Identity).
resource "kubernetes_service_account_v1" "app" {
  for_each = local.apps

  metadata {
    name      = each.key
    namespace = kubernetes_namespace_v1.app[each.key].metadata[0].name
    annotations = {
      "iam.gke.io/gcp-service-account" = var.gsa_emails[each.key]
    }
  }
}

# Non-sensitive configuration. Secrets would come from Secret Manager, not from here.
resource "kubernetes_config_map_v1" "app" {
  for_each = local.apps

  metadata {
    name      = "${each.key}-config"
    namespace = kubernetes_namespace_v1.app[each.key].metadata[0].name
  }

  data = merge(
    {
      APP_NAME     = each.key
      CLUSTER_NAME = var.cluster_name
      APP_VERSION  = var.image_tag
    },
    var.tracing_enabled ? {
      TRACING_ENABLED      = "true"
      TRACE_SAMPLE_RATIO   = tostring(var.trace_sample_ratio)
      GOOGLE_CLOUD_PROJECT = var.project_id
    } : {},
    # v3 settings. Images before v3 ignore the keys, but the startup probe below is not harmless to old pods,
    # so everything v3 sits behind one switch that can be turned on one cluster at a time.
    var.v3_features_enabled ? merge(
      {
        PROFILER_ENABLED     = "true"
        GOOGLE_CLOUD_PROJECT = var.project_id
      },
      each.key == "app-a" ? { APP_SECRET_NAME = "projects/${var.project_id}/secrets/app-a-api-token" } : {},
    ) : {},
    each.value.extra_env,
  )
}

resource "kubernetes_deployment_v1" "app" {
  for_each = local.apps

  metadata {
    name      = each.key
    namespace = kubernetes_namespace_v1.app[each.key].metadata[0].name
    labels    = { app = each.key }
  }

  spec {
    replicas = var.replicas

    selector {
      match_labels = { app = each.key }
    }

    strategy {
      type = "RollingUpdate"
      rolling_update {
        max_surge       = "1"
        max_unavailable = "0"
      }
    }

    template {
      metadata {
        labels = {
          app     = each.key
          version = var.image_tag
        }
      }

      spec {
        service_account_name = kubernetes_service_account_v1.app[each.key].metadata[0].name

        security_context {
          run_as_non_root = true
          seccomp_profile {
            type = "RuntimeDefault"
          }
        }

        topology_spread_constraint {
          max_skew           = 1
          topology_key       = "kubernetes.io/hostname"
          when_unsatisfiable = "ScheduleAnyway"
          label_selector {
            match_labels = { app = each.key }
          }
        }

        container {
          name  = "app"
          image = "${var.image_registry}/${each.key}:${var.image_tag}"

          port {
            container_port = 8080
          }

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.app[each.key].metadata[0].name
            }
          }

          resources {
            requests = {
              cpu    = "50m"
              memory = "64Mi"
            }
            limits = {
              cpu    = "250m"
              memory = "192Mi"
            }
          }

          # v3 starts in about 8 s at 0.25 CPU (the Profiler agent adds about 4 s), so the liveness probe must not
          # run until the app is up. Failure threshold 30 x period 2 s allows up to 60 s.
          dynamic "startup_probe" {
            for_each = var.v3_features_enabled ? [1] : []
            content {
              http_get {
                path = "/healthz"
                port = 8080
              }
              period_seconds    = 2
              failure_threshold = 30
            }
          }

          liveness_probe {
            http_get {
              path = "/healthz"
              port = 8080
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }

          readiness_probe {
            http_get {
              path = "/readyz"
              port = 8080
            }
            initial_delay_seconds = 3
            period_seconds        = 5
          }

          # Gives the load balancer time to stop routing to a pod before it receives SIGTERM, so a rolling
          # update does not fail requests that arrive while the pod is being removed from the NEG.
          dynamic "lifecycle" {
            for_each = var.pre_stop_drain_seconds > 0 ? [1] : []
            content {
              pre_stop {
                exec {
                  command = ["sleep", tostring(var.pre_stop_drain_seconds)]
                }
              }
            }
          }

          security_context {
            allow_privilege_escalation = false
            read_only_root_filesystem  = true
            capabilities {
              drop = ["ALL"]
            }
          }
        }
      }
    }
  }

  # The HPA owns the replica count once it exists.
  lifecycle {
    ignore_changes = [spec[0].replicas]
  }
}

# ClusterIP service. The NEG annotation makes GKE create a standalone network endpoint
# group that the global load balancer uses as a backend.
resource "kubernetes_service_v1" "app" {
  for_each = local.apps

  metadata {
    name      = each.key
    namespace = kubernetes_namespace_v1.app[each.key].metadata[0].name
    annotations = {
      "cloud.google.com/neg" = jsonencode({ exposed_ports = { "80" = { name = "${each.key}-neg" } } })
    }
  }

  spec {
    type     = "ClusterIP"
    selector = { app = each.key }

    port {
      port        = 80
      target_port = "8080"
    }
  }

  # GKE writes the NEG status back onto the Service; Terraform must not remove it.
  lifecycle {
    ignore_changes = [metadata[0].annotations["cloud.google.com/neg-status"]]
  }
}

resource "kubernetes_horizontal_pod_autoscaler_v2" "app" {
  for_each = local.apps

  metadata {
    name      = each.key
    namespace = kubernetes_namespace_v1.app[each.key].metadata[0].name
  }

  spec {
    min_replicas = var.replicas
    max_replicas = var.hpa_max_replicas

    scale_target_ref {
      api_version = "apps/v1"
      kind        = "Deployment"
      name        = kubernetes_deployment_v1.app[each.key].metadata[0].name
    }

    metric {
      type = "Resource"
      resource {
        name = "cpu"
        target {
          type                = "Utilization"
          average_utilization = var.cpu_target_percent
        }
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "app" {
  for_each = local.apps

  metadata {
    name      = each.key
    namespace = kubernetes_namespace_v1.app[each.key].metadata[0].name
  }

  spec {
    min_available = "1"
    selector {
      match_labels = { app = each.key }
    }
  }
}
