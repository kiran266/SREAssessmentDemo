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
