data "terraform_remote_state" "foundation" {
  backend = "gcs"

  config = {
    bucket = "${var.project_id}-tfstate"
    prefix = "01-foundation"
  }
}

locals {
  registry = data.terraform_remote_state.foundation.outputs.artifact_registry_url
  apps     = ["app-a", "app-b"]

  # Observability permissions each app identity needs (used by Trace, Profiler and Error Reporting).
  app_roles = ["roles/cloudtrace.agent", "roles/cloudprofiler.agent", "roles/errorreporting.writer"]

  app_role_bindings = {
    for pair in setproduct(local.apps, local.app_roles) :
    "${pair[0]}|${pair[1]}" => { app = pair[0], role = pair[1] }
  }
}

# One Google service account per app. The Kubernetes service accounts in each cluster
# impersonate it through Workload Identity, so no key files exist.
resource "google_service_account" "app" {
  for_each = toset(local.apps)

  account_id   = "${each.key}-runtime"
  display_name = "Runtime identity for ${each.key}"
}

resource "google_project_iam_member" "app" {
  for_each = local.app_role_bindings

  project = var.project_id
  role    = each.value.role
  member  = google_service_account.app[each.value.app].member
}

resource "google_service_account_iam_member" "workload_identity" {
  for_each = toset(local.apps)

  service_account_id = google_service_account.app[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[${each.key}/${each.key}]"
}

module "workloads_primary" {
  source = "../modules/workloads"

  providers = {
    kubernetes = kubernetes.primary
  }

  cluster_name   = "gke-primary"
  image_registry = local.registry
  image_tag      = var.image_tag
  replicas       = var.replicas
  gsa_emails     = { for k, sa in google_service_account.app : k => sa.email }

  depends_on = [google_service_account_iam_member.workload_identity]
}

module "workloads_secondary" {
  source = "../modules/workloads"

  providers = {
    kubernetes = kubernetes.secondary
  }

  cluster_name   = "gke-secondary"
  image_registry = local.registry
  image_tag      = var.image_tag
  replicas       = var.replicas
  gsa_emails     = { for k, sa in google_service_account.app : k => sa.email }

  depends_on = [google_service_account_iam_member.workload_identity]
}
