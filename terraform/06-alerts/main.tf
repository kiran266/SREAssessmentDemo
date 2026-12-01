# Alert policies for the three signals that matter most: user-facing errors,
# unstable pods, and a broken log pipeline. Standalone layer: nothing else depends on it.

resource "google_monitoring_notification_channel" "email" {
  display_name = "SRE on-call email"
  type         = "email"
  labels = {
    email_address = var.alert_email
  }
}

# 1. Share of load balancer requests answered with 5xx stays above 2% for 5 minutes.
# Note: the demo apps return deliberate errors (3-9% of load-test traffic), so this will also fire while the load generator runs.
resource "google_monitoring_alert_policy" "lb_5xx" {
  display_name = "SRE: load balancer 5xx ratio above 2%"
  combiner     = "OR"

  conditions {
    display_name = "5xx / all requests > 2% for 5 min"
    condition_threshold {
      filter             = "resource.type=\"https_lb_rule\" AND metric.type=\"loadbalancing.googleapis.com/https/request_count\" AND metric.labels.response_code_class=500"
      denominator_filter = "resource.type=\"https_lb_rule\" AND metric.type=\"loadbalancing.googleapis.com/https/request_count\""
      comparison         = "COMPARISON_GT"
      threshold_value    = 0.02
      duration           = "300s"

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
    content   = "Check `scripts/verify.ps1`, the Grafana error-rate panel, and `docs/troubleshooting.md`. Look for an unhealthy backend or a failed cluster."
  }
}

# 2. More than 3 container restarts in 10 minutes in the app namespaces (crash loop).
resource "google_monitoring_alert_policy" "pod_restarts" {
  display_name = "SRE: container restarts above 3 in 10 min"
  combiner     = "OR"

  conditions {
    display_name = "restart_count delta > 3 over 10 min"
    condition_threshold {
      filter          = "resource.type=\"k8s_container\" AND metric.type=\"kubernetes.io/container/restart_count\" AND resource.labels.namespace_name=monitoring.regex.full_match(\"app-a|app-b\")"
      comparison      = "COMPARISON_GT"
      threshold_value = 3
      duration        = "0s"

      aggregations {
        alignment_period     = "600s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.labels.cluster_name", "resource.labels.namespace_name"]
      }
      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    mime_type = "text/markdown"
    content   = "Run `kubectl --context <cluster> -n <namespace> describe pod` and `logs --previous`."
  }
}

# 3. A log sink failed to deliver entries to BigQuery (this was the featured incident).
resource "google_monitoring_alert_policy" "log_export_errors" {
  display_name = "SRE: log export to BigQuery failing"
  combiner     = "OR"

  conditions {
    display_name = "sink export errors > 0"
    condition_threshold {
      filter          = "resource.type=\"logging_sink\" AND metric.type=\"logging.googleapis.com/exports/error_count\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.labels.name"]
      }
      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    mime_type = "text/markdown"
    content   = "Query `gke_system_logs.export_errors` in BigQuery; see the invalid_schema incident in `docs/troubleshooting.md`."
  }
}
