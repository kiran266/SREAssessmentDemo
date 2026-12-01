locals {
  apps = ["app-a", "app-b"]

  # The cluster each NEG lives in. NEGs are zonal and are created by GKE from the
  # cloud.google.com/neg annotation on each Service (see terraform/modules/workloads).
  neg_zones = {
    primary   = var.primary_zone
    secondary = var.secondary_zone
  }

  # App A serves the root path; /a/ and /b/ route to each app with the prefix stripped.
  path_prefix = {
    "app-a" = "/a"
    "app-b" = "/b"
  }
}

data "google_compute_network_endpoint_group" "neg" {
  for_each = {
    for pair in setproduct(local.apps, keys(local.neg_zones)) :
    "${pair[0]}|${pair[1]}" => { app = pair[0], zone = local.neg_zones[pair[1]] }
  }

  name = "${each.value.app}-neg"
  zone = each.value.zone
}

resource "google_compute_global_address" "lb" {
  name         = "sre-lb-ip"
  address_type = "EXTERNAL"
  ip_version   = "IPV4"

  # The DNS records and any certificate depend on this address. A recreated address would be a new IP,
  # leaving the domain pointing nowhere. scripts/teardown.ps1 -ReleaseProtected lifts this on purpose.
  lifecycle {
    prevent_destroy = true
  }
}

# Probes each pod endpoint on its serving port (8080); the firewall allows Google's probe ranges.
resource "google_compute_health_check" "app" {
  name                = "sre-app-health-check"
  check_interval_sec  = 10
  timeout_sec         = 5
  healthy_threshold   = 2
  unhealthy_threshold = 3

  http_health_check {
    request_path       = "/healthz"
    port_specification = "USE_SERVING_PORT"
  }

  log_config {
    enable = false
  }
}

resource "google_compute_backend_service" "app" {
  for_each = toset(local.apps)

  name                  = "${each.key}-backend"
  protocol              = "HTTP"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  timeout_sec           = 30
  health_checks         = [google_compute_health_check.app.id]

  # Cloud Armor policy from armor.tf; empty when enable_armor is false.
  security_policy = local.armor_enabled ? google_compute_security_policy.app[0].id : null

  # Request logs are exported to BigQuery (lb_logs) by the foundation layer's sink.
  log_config {
    enable      = true
    sample_rate = 1.0
  }

  dynamic "backend" {
    for_each = local.neg_zones
    content {
      group                 = data.google_compute_network_endpoint_group.neg["${each.key}|${backend.key}"].id
      balancing_mode        = "RATE"
      max_rate_per_endpoint = var.max_rate_per_endpoint
      capacity_scaler       = 1.0
    }
  }
}

resource "google_compute_url_map" "app" {
  name            = "sre-url-map"
  default_service = google_compute_backend_service.app["app-a"].id

  host_rule {
    hosts        = ["*"]
    path_matcher = "apps"
  }

  path_matcher {
    name            = "apps"
    default_service = google_compute_backend_service.app["app-a"].id

    dynamic "route_rules" {
      for_each = {
        for pair in setproduct(local.apps, ["exact", "prefix"]) :
        "${pair[0]}|${pair[1]}" => { app = pair[0], kind = pair[1] }
      }
      content {
        priority = (index(local.apps, route_rules.value.app) * 2) + (route_rules.value.kind == "exact" ? 1 : 2)
        service  = google_compute_backend_service.app[route_rules.value.app].id

        match_rules {
          full_path_match = route_rules.value.kind == "exact" ? local.path_prefix[route_rules.value.app] : null
          prefix_match    = route_rules.value.kind == "prefix" ? "${local.path_prefix[route_rules.value.app]}/" : null
        }

        route_action {
          url_rewrite {
            path_prefix_rewrite = "/"
          }
        }
      }
    }
  }
}

resource "google_compute_target_http_proxy" "app" {
  name = "sre-http-proxy"
  # With redirect_http_to_https the proxy uses the redirect map from https.tf; otherwise the original map.
  url_map = local.redirect_enabled ? google_compute_url_map.http_redirect[0].id : google_compute_url_map.app.id
}

resource "google_compute_global_forwarding_rule" "http" {
  name                  = "sre-http-forwarding-rule"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_protocol           = "TCP"
  port_range            = "80"
  ip_address            = google_compute_global_address.lb.id
  target                = google_compute_target_http_proxy.app.id
}
