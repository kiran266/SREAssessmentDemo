# Monitoring for Cloud Armor decisions (see docs/decisions.md, D13).
# One log-based metric counts every request that went through the policy, labelled by outcome and rule, so the alerts below
# and the Grafana panel all read the same numbers. It reads the enforcedSecurityPolicy fields the load balancer writes.

resource "google_logging_metric" "armor_decisions" {
  name        = "sre_armor_decisions"
  description = "Load balancer requests evaluated by the Cloud Armor policy, by outcome (ACCEPT or DENY) and rule priority."
  filter      = "resource.type=\"http_load_balancer\" AND jsonPayload.enforcedSecurityPolicy.outcome:*"

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key         = "outcome"
      value_type  = "STRING"
      description = "ACCEPT or DENY"
    }
    labels {
      key         = "rule"
      value_type  = "STRING"
      description = "Priority of the rule that decided: 1000 SQL injection, 1010 XSS, 1020 rate limit, 2147483647 default allow"
    }
    labels {
      key         = "backend"
      value_type  = "STRING"
      description = "Backend service name"
    }
  }

  label_extractors = {
    outcome = "EXTRACT(jsonPayload.enforcedSecurityPolicy.outcome)"
    rule    = "EXTRACT(jsonPayload.enforcedSecurityPolicy.priority)"
    backend = "EXTRACT(resource.labels.backend_service_name)"
  }
}

locals {
  # In Cloud Monitoring this log-based metric is attached to resource type l7_lb_rule, not to the log's http_load_balancer.
  armor_metric = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.armor_decisions.name}\" AND resource.type=\"l7_lb_rule\""
}

# A. The WAF rules (SQL injection 1000, XSS 1010) are blocking: someone is probing the site.
resource "google_monitoring_alert_policy" "armor_waf_denies" {
  display_name = "SRE: Cloud Armor blocked more than 5 attacks in 5 min"
  combiner     = "OR"

  conditions {
    display_name = "WAF denies (rules 1000 and 1010) > 5 in 5 min"
    condition_threshold {
      filter          = "${local.armor_metric} AND metric.labels.outcome=\"DENY\" AND metric.labels.rule=monitoring.regex.full_match(\"1000|1010\")"
      comparison      = "COMPARISON_GT"
      threshold_value = 5
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
      }
      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    mime_type = "text/markdown"
    content   = "Cloud Armor is blocking SQL injection or XSS payloads. Check who is sending them: run `observability/bigquery/08_cloud_armor_decisions.sql`, or read the load balancer logs for `jsonPayload.enforcedSecurityPolicy.outcome=\"DENY\"`. Blocked requests never reach the apps, so this is usually informational. If real users are affected, set `armor_enforce = false` in `terraform/04-lb` (see D11)."
  }
}

# B. A single client is exceeding 600 requests a minute and being throttled (429).
resource "google_monitoring_alert_policy" "armor_rate_denies" {
  display_name = "SRE: Cloud Armor rate limit denied more than 20 requests in 5 min"
  combiner     = "OR"

  conditions {
    display_name = "Rate-limit denies (rule 1020) > 20 in 5 min"
    condition_threshold {
      filter          = "${local.armor_metric} AND metric.labels.outcome=\"DENY\" AND metric.labels.rule=\"1020\""
      comparison      = "COMPARISON_GT"
      threshold_value = 20
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
      }
      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    mime_type = "text/markdown"
    content   = "One client IP is sending more than about 600 requests a minute and is being answered with 429. This can be a scraper, a runaway script, or our own load test (the default load generator sends about 500 a minute and should not trigger it). Check the client IP in the load balancer logs (`httpRequest.remoteIp`)."
  }
}

# C. Guard against false positives: if denies become a large share of all traffic, real users may be affected.
resource "google_monitoring_alert_policy" "armor_deny_ratio" {
  display_name = "SRE: Cloud Armor denying more than 5% of requests for 10 min"
  combiner     = "OR"

  conditions {
    display_name = "denied / all requests > 5% for 10 min"
    condition_threshold {
      filter             = "${local.armor_metric} AND metric.labels.outcome=\"DENY\""
      denominator_filter = local.armor_metric
      comparison         = "COMPARISON_GT"
      threshold_value    = 0.05
      duration           = "600s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
      }
      denominator_aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
      }
      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    mime_type = "text/markdown"
    content   = "More than 5% of requests have been denied by Cloud Armor for 10 minutes. That is either a real attack or a rule blocking legitimate traffic (a false positive). Run `observability/bigquery/08_cloud_armor_decisions.sql` and look at which rule and which paths. If it is a false positive, set `armor_enforce = false` in `terraform/04-lb` to return to preview while you tune (see D11)."
  }
}
