# Additional dashboards. Each template lives next to the platform dashboard template and is rendered
# with the same variables. The platform dashboard stays in main.tf.
locals {
  extra_dashboards = {
    cluster_health = "dashboard-cluster-health.json.tmpl"
    network_edge   = "dashboard-network-edge.json.tmpl"
    audit          = "dashboard-audit.json.tmpl"
  }
}

resource "grafana_dashboard" "extra" {
  for_each = local.extra_dashboards

  folder    = grafana_folder.sre.uid
  overwrite = true

  config_json = templatefile("${path.module}/../../observability/grafana/${each.value}", {
    project_id     = var.project_id
    bq_uid         = grafana_data_source.bigquery.uid
    monitoring_uid = grafana_data_source.monitoring.uid
    bq_location    = var.bq_location
  })
}
