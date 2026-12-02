# A real secret read by App A at startup (decision D18).
#
# Unlike the two demo secrets in main.tf, this one has NO version in Terraform: a value written here would be stored
# in the Terraform state. The value is added outside Terraform (see the output below), so it never enters the state
# or the repository.

resource "google_secret_manager_secret" "app_a_token" {
  secret_id = "app-a-api-token"
  labels    = var.labels

  replication {
    auto {}
  }
}

# Least privilege: only App A's runtime identity, and only this one secret. The identity itself is created in
# 03-workloads, so this layer must be applied after it.
resource "google_secret_manager_secret_iam_member" "app_a_token" {
  secret_id = google_secret_manager_secret.app_a_token.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:app-a-runtime@${var.project_id}.iam.gserviceaccount.com"
}

output "app_a_token_add_version_command" {
  description = "Adds the secret value outside Terraform. Replace the value; the example is a placeholder."
  value       = "'<value>' | gcloud secrets versions add ${google_secret_manager_secret.app_a_token.secret_id} --project=${var.project_id} --data-file=-"
}
