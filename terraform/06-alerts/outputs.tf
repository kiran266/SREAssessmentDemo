output "alert_policies" {
  value = {
    lb_5xx            = google_monitoring_alert_policy.lb_5xx.display_name
    pod_restarts      = google_monitoring_alert_policy.pod_restarts.display_name
    log_export_errors = google_monitoring_alert_policy.log_export_errors.display_name
  }
}
