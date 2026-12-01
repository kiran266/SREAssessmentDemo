output "network_name" {
  value = google_compute_network.vpc.name
}

output "gke_subnets" {
  description = "Subnet and secondary range names consumed by the cluster layer."
  value = {
    for k, s in local.subnets : k => {
      name          = google_compute_subnetwork.gke[k].name
      region        = s.region
      pods_range    = s.pods_name
      service_range = s.service_name
    }
  }
}

output "node_tag" {
  value = local.node_tag
}

output "node_service_account" {
  value = google_service_account.gke_nodes.email
}

output "cicd_service_account" {
  value = google_service_account.cicd.email
}

output "grafana_service_account" {
  value = google_service_account.grafana_reader.email
}

output "artifact_registry_url" {
  value = "${google_artifact_registry_repository.apps.location}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.apps.repository_id}"
}

output "log_datasets" {
  value = { for k, d in google_bigquery_dataset.logs : k => "${var.project_id}.${d.dataset_id}" }
}

output "log_sinks" {
  value = { for k, s in google_logging_project_sink.logs : k => s.name }
}
