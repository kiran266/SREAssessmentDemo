# HTTPS for the registered domain (see docs/decisions.md, D10).
# A separate file on purpose: nothing here edits the existing HTTP resources, and enable_https = false
# removes every resource in this file. The HTTPS proxy reuses the existing URL map, so routing is identical.

locals {
  https_domains = var.enable_https ? [var.domain_name, "www.${var.domain_name}"] : []
  https_enabled = length(local.https_domains) > 0
}

# Google-managed certificate. It is issued only after DNS resolves to this load balancer's IP and the
# port-443 rule exists, so status stays PROVISIONING for a while (usually well under an hour).
# The name changes with the domain list; create_before_destroy avoids an HTTPS gap when it is replaced.
resource "google_compute_managed_ssl_certificate" "app" {
  count = local.https_enabled ? 1 : 0

  name = "sre-cert-${substr(md5(join(",", sort(local.https_domains))), 0, 8)}"

  managed {
    domains = local.https_domains
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_compute_ssl_policy" "app" {
  count = local.https_enabled ? 1 : 0

  name            = "sre-ssl-policy"
  profile         = "MODERN"
  min_tls_version = "TLS_1_2"
}

resource "google_compute_target_https_proxy" "app" {
  count = local.https_enabled ? 1 : 0

  name             = "sre-https-proxy"
  url_map          = google_compute_url_map.app.id
  ssl_certificates = [google_compute_managed_ssl_certificate.app[0].id]
  ssl_policy       = google_compute_ssl_policy.app[0].id
}

# Same static IP as the HTTP rule, different port.
resource "google_compute_global_forwarding_rule" "https" {
  count = local.https_enabled ? 1 : 0

  name                  = "sre-https-forwarding-rule"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_protocol           = "TCP"
  port_range            = "443"
  ip_address            = google_compute_global_address.lb.id
  target                = google_compute_target_https_proxy.app[0].id
}

locals {
  redirect_enabled = local.https_enabled && var.redirect_http_to_https
}

# Port-80 URL map used only when the redirect is on. The domain names get a 301 to HTTPS; every other host
# (the raw IP, whose address the certificate does not cover) is routed exactly like sre-url-map. A redirect rule
# in sre-url-map itself would also fire for HTTPS requests and loop, which is why this is a separate map.
# The route rules below are a copy of the ones in main.tf; keep them in step.
resource "google_compute_url_map" "http_redirect" {
  count = local.redirect_enabled ? 1 : 0

  name            = "sre-http-redirect-map"
  default_service = google_compute_backend_service.app["app-a"].id

  host_rule {
    hosts        = local.https_domains
    path_matcher = "redirect"
  }

  host_rule {
    hosts        = ["*"]
    path_matcher = "apps"
  }

  path_matcher {
    name = "redirect"

    default_url_redirect {
      https_redirect         = true
      redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
      strip_query            = false
    }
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