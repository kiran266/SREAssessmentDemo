# Cloud Armor WAF policy for both backend services (see docs/decisions.md, D11).
# A separate file on purpose: enable_armor = false removes the policy and detaches it from the backends.
# Rules start in preview (evaluated and logged, not enforced); armor_enforce = true switches the two WAF rules on.

locals {
  armor_enabled = var.enable_armor
}

resource "google_compute_security_policy" "app" {
  count = local.armor_enabled ? 1 : 0

  name        = "sre-armor-policy"
  description = "WAF rules for the SRE assessment load balancer"

  rule {
    priority    = 1000
    action      = "deny(403)"
    preview     = !var.armor_enforce
    description = "SQL injection (preconfigured rules, sensitivity 1 = least aggressive)"

    match {
      expr {
        expression = "evaluatePreconfiguredWaf('sqli-v33-stable', {'sensitivity': 1})"
      }
    }
  }

  rule {
    priority    = 1010
    action      = "deny(403)"
    preview     = !var.armor_enforce
    description = "Cross-site scripting (preconfigured rules, sensitivity 1)"

    match {
      expr {
        expression = "evaluatePreconfiguredWaf('xss-v33-stable', {'sensitivity': 1})"
      }
    }
  }

  # Always preview: the project's own load generator exceeds any sensible per-IP limit (about 1,000 requests a minute).
  rule {
    priority    = 1020
    action      = "throttle"
    preview     = true
    description = "Rate limit: 600 requests per minute per client IP (preview only)"

    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }

    rate_limit_options {
      conform_action = "allow"
      exceed_action  = "deny(429)"
      enforce_on_key = "IP"

      rate_limit_threshold {
        count        = 600
        interval_sec = 60
      }
    }
  }

  # Required default rule.
  rule {
    priority    = 2147483647
    action      = "allow"
    description = "Default rule: allow everything else"

    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }
}
