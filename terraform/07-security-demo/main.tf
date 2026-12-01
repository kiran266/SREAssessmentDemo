# Secret Manager + Workload Identity demo (see docs/decisions.md, D4).
# Secrets are global (automatic replication), and the Workload Identity member is keyed on
# namespace/name rather than on a cluster, so one identity serves both clusters.

locals {
  ksa_namespace = "secrets-demo"
  ksa_name      = "secrets-demo"
}

resource "google_secret_manager_secret" "allowed" {
  secret_id = "demo-api-key"
  labels    = var.labels

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "allowed" {
  secret      = google_secret_manager_secret.allowed.id
  secret_data = "not-a-real-secret"
}

resource "google_secret_manager_secret" "forbidden" {
  secret_id = "demo-forbidden"
  labels    = var.labels

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "forbidden" {
  secret      = google_secret_manager_secret.forbidden.id
  secret_data = "also-not-a-real-secret"
}

resource "google_service_account" "demo" {
  account_id   = "secrets-demo"
  display_name = "Secret Manager Workload Identity demo"
}

# Least privilege: access to one secret only, not the project.
resource "google_secret_manager_secret_iam_member" "allowed" {
  secret_id = google_secret_manager_secret.allowed.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.demo.member
}

# Namespace/name based, so the same binding is valid from both clusters.
resource "google_service_account_iam_member" "workload_identity" {
  service_account_id = google_service_account.demo.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[${local.ksa_namespace}/${local.ksa_name}]"
}

module "primary" {
  source = "../modules/secrets-demo-cluster"
  providers = {
    kubernetes = kubernetes.primary
  }

  cluster_name = "gke-primary"
  namespace    = local.ksa_namespace
  ksa_name     = local.ksa_name
  gsa_email    = google_service_account.demo.email
  project_id   = var.project_id
  allowed      = google_secret_manager_secret.allowed.secret_id
  forbidden    = google_secret_manager_secret.forbidden.secret_id

  depends_on = [google_service_account_iam_member.workload_identity, google_secret_manager_secret_iam_member.allowed]
}

module "secondary" {
  source = "../modules/secrets-demo-cluster"
  providers = {
    kubernetes = kubernetes.secondary
  }

  cluster_name = "gke-secondary"
  namespace    = local.ksa_namespace
  ksa_name     = local.ksa_name
  gsa_email    = google_service_account.demo.email
  project_id   = var.project_id
  allowed      = google_secret_manager_secret.allowed.secret_id
  forbidden    = google_secret_manager_secret.forbidden.secret_id

  depends_on = [google_service_account_iam_member.workload_identity, google_secret_manager_secret_iam_member.allowed]
}
