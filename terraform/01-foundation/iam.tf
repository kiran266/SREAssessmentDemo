locals {
  node_roles = [
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/monitoring.viewer",
    "roles/stackdriver.resourceMetadata.writer",
  ]

  team_roles = {
    dev = ["roles/container.developer", "roles/logging.viewer"]
    ops = ["roles/container.viewer", "roles/monitoring.editor", "roles/logging.viewer"]
    sre = ["roles/container.admin", "roles/monitoring.admin", "roles/logging.viewer", "roles/bigquery.jobUser"]
  }

  team_bindings = {
    for b in flatten([
      for team, members in var.team_members : [
        for m in members : [
          for r in local.team_roles[team] : {
            key    = "${team}|${m}|${r}"
            member = m
            role   = r
          }
        ]
      ]
    ]) : b.key => b
  }
}

# Dedicated, least-privilege identity for GKE nodes (instead of the default Compute account).
resource "google_service_account" "gke_nodes" {
  account_id   = "gke-nodes"
  display_name = "GKE node service account"

  depends_on = [google_project_service.apis]
}

resource "google_project_iam_member" "gke_nodes" {
  for_each = toset(local.node_roles)

  project = var.project_id
  role    = each.value
  member  = google_service_account.gke_nodes.member
}

resource "google_artifact_registry_repository_iam_member" "nodes_pull" {
  location   = google_artifact_registry_repository.apps.location
  repository = google_artifact_registry_repository.apps.name
  role       = "roles/artifactregistry.reader"
  member     = google_service_account.gke_nodes.member
}

# CI/CD identity: push images and deploy to GKE.
resource "google_service_account" "cicd" {
  account_id   = "cicd-deployer"
  display_name = "CI/CD service account"

  depends_on = [google_project_service.apis]
}

resource "google_artifact_registry_repository_iam_member" "cicd_push" {
  location   = google_artifact_registry_repository.apps.location
  repository = google_artifact_registry_repository.apps.name
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.cicd.member
}

resource "google_project_iam_member" "cicd_deploy" {
  project = var.project_id
  role    = "roles/container.developer"
  member  = google_service_account.cicd.member
}

# Identity for the Grafana data sources. No key is created here; one is created
# only in the Grafana phase and is never committed.
resource "google_service_account" "grafana_reader" {
  account_id   = "grafana-reader"
  display_name = "Grafana read-only access to logs and metrics"

  depends_on = [google_project_service.apis]
}

resource "google_project_iam_member" "grafana_reader" {
  for_each = toset(["roles/monitoring.viewer", "roles/bigquery.jobUser"])

  project = var.project_id
  role    = each.value
  member  = google_service_account.grafana_reader.member
}

# Dev, Ops and SRE roles. Bindings exist only when members are provided.
resource "google_project_iam_member" "team" {
  for_each = local.team_bindings

  project = var.project_id
  role    = each.value.role
  member  = each.value.member
}
