locals {
  app_namespace_regex = "^(${join("|", var.app_namespaces)})$"

  # One dataset per sink keeps each exported schema separate and easy to query.
  log_exports = {
    app = {
      dataset_id  = "app_logs"
      description = "Application container logs from the app namespaces"
      filter      = "resource.type=\"k8s_container\" AND resource.labels.namespace_name=~\"${local.app_namespace_regex}\""
    }
    gke = {
      dataset_id  = "gke_system_logs"
      description = "GKE cluster, node, pod, control-plane and event logs"
      filter      = "resource.type=(\"k8s_cluster\" OR \"k8s_node\" OR \"k8s_pod\" OR \"k8s_control_plane_component\") OR logName:\"logs/events\""
    }
    lb = {
      dataset_id  = "lb_logs"
      description = "HTTP(S) load balancer request logs"
      filter      = "resource.type=\"http_load_balancer\""
    }
    network = {
      dataset_id  = "network_logs"
      description = "VPC flow logs and firewall rule logs"
      filter      = "resource.type=\"gce_subnetwork\" AND (logName:\"vpc_flows\" OR logName:\"firewall\")"
    }
  }
}

resource "google_bigquery_dataset" "logs" {
  for_each = local.log_exports

  dataset_id                  = each.value.dataset_id
  description                 = each.value.description
  location                    = var.bq_location
  delete_contents_on_destroy  = true
  default_table_expiration_ms = var.log_table_expiration_days * 24 * 60 * 60 * 1000
  labels                      = var.labels

  depends_on = [google_project_service.apis]
}

resource "google_logging_project_sink" "logs" {
  for_each = local.log_exports

  name                   = "${each.key}-logs-to-bigquery"
  destination            = "bigquery.googleapis.com/projects/${var.project_id}/datasets/${google_bigquery_dataset.logs[each.key].dataset_id}"
  filter                 = each.value.filter
  unique_writer_identity = true

  bigquery_options {
    use_partitioned_tables = true
  }
}

# The sink writes with its own identity, which needs write access on its dataset only.
resource "google_bigquery_dataset_iam_member" "sink_writer" {
  for_each = local.log_exports

  dataset_id = google_bigquery_dataset.logs[each.key].dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_logging_project_sink.logs[each.key].writer_identity
}

# Grafana reads the exported logs.
resource "google_bigquery_dataset_iam_member" "grafana_viewer" {
  for_each = local.log_exports

  dataset_id = google_bigquery_dataset.logs[each.key].dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = google_service_account.grafana_reader.member
}
