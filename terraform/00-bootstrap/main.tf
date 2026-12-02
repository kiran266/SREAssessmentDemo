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

# Resource hierarchy: Organization -> SRE-Assessment folder -> project. Only the folder is managed here.
# The project itself is not in Terraform, so it is moved into the folder once with gcloud (see the output).
resource "google_folder" "sre" {
  count = var.organization_id == null ? 0 : 1

  display_name        = "SRE-Assessment"
  parent              = "organizations/${var.organization_id}"
  deletion_protection = true

  lifecycle {
    prevent_destroy = true
  }
}

output "folder_id" {
  description = "Numeric ID of the SRE-Assessment folder, or null when no organization was given."
  value       = one(google_folder.sre[*].folder_id)
}

output "move_project_command" {
  description = "One-time command that places the project in the folder."
  value       = one(google_folder.sre[*].folder_id) == null ? null : "scripts/move-project-to-folder.ps1 -ProjectId ${var.project_id} -FolderId ${one(google_folder.sre[*].folder_id)}"
}
