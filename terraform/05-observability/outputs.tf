output "dashboard_url" {
  value = grafana_dashboard.platform.url
}

output "data_sources" {
  value = {
    bigquery   = grafana_data_source.bigquery.uid
    monitoring = grafana_data_source.monitoring.uid
  }
}

output "extra_dashboard_urls" {
  value = { for k, d in grafana_dashboard.extra : k => d.url }
}
