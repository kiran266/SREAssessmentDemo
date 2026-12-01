# Remote state bucket for all other layers. This layer keeps its own state locally
# (gitignored), because it creates the bucket the other layers store state in.

resource "google_storage_bucket" "tfstate" {
  name                        = "${var.project_id}-tfstate"
  location                    = var.primary_region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = var.state_force_destroy
  labels                      = var.labels

  # Losing this bucket loses the state of every layer; versioning below is not a backup.
  lifecycle {
    prevent_destroy = true
  }

  versioning {
    enabled = true
  }

  lifecycle_rule {
    condition {
      num_newer_versions = 10
      with_state         = "ARCHIVED"
    }
    action {
      type = "Delete"
    }
  }
}

output "state_bucket" {
  description = "Use as -backend-config=\"bucket=...\" in the other layers."
  value       = google_storage_bucket.tfstate.name
}
