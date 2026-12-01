resource "google_artifact_registry_repository" "apps" {
  location      = var.primary_region
  repository_id = "apps"
  description   = "Container images for the two web applications"
  format        = "DOCKER"
  labels        = var.labels

  depends_on = [google_project_service.apis]
}
