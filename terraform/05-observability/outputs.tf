output "dashboard_url" {
  value = grafana_dashboard.platform.url
}

output "data_sources" {
  value = {
    bigquery   = grafana_data_source.bigquery.uid
    monitoring = grafana_data_source.monitoring.uid
  }
}
