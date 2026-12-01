locals {
  gcp_key = jsondecode(file(pathexpand(var.grafana_gcp_key_file)))

  # Both data sources authenticate as the grafana-reader service account (read-only roles).
  gcp_json_data = {
    authenticationType = "jwt"
    defaultProject     = var.project_id
    clientEmail        = local.gcp_key.client_email
    tokenUri           = "https://oauth2.googleapis.com/token"
  }
}

resource "grafana_data_source" "bigquery" {
  type = "grafana-bigquery-datasource"
  name = "BigQuery (logs)"
  uid  = "sre-bigquery"

  json_data_encoded = jsonencode(merge(local.gcp_json_data, {
    processingLocation = var.bq_location
  }))

  secure_json_data_encoded = jsonencode({
    privateKey = local.gcp_key.private_key
  })
}

resource "grafana_data_source" "monitoring" {
  type = "stackdriver"
  name = "Google Cloud Monitoring"
  uid  = "sre-monitoring"

  json_data_encoded = jsonencode(local.gcp_json_data)

  secure_json_data_encoded = jsonencode({
    privateKey = local.gcp_key.private_key
  })
}

resource "grafana_folder" "sre" {
  title = "SRE Assessment"
  uid   = "sre-assessment"
}

resource "grafana_dashboard" "platform" {
  folder    = grafana_folder.sre.uid
  overwrite = true

  config_json = templatefile("${path.module}/../../observability/grafana/dashboard.json.tmpl", {
    project_id     = var.project_id
    bq_uid         = grafana_data_source.bigquery.uid
    monitoring_uid = grafana_data_source.monitoring.uid
    bq_location    = var.bq_location
  })
}
