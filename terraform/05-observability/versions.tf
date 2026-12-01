terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    grafana = {
      source  = "grafana/grafana"
      version = "~> 3.0"
    }
  }

  # terraform init -backend-config="bucket=<project>-tfstate" -backend-config="prefix=05-observability"
  backend "gcs" {}
}

provider "google" {
  project               = var.project_id
  region                = var.primary_region
  user_project_override = true
  billing_project       = var.project_id
}

# The token is read from a file outside the repository so it never appears in code or state inputs.
provider "grafana" {
  url  = var.grafana_url
  auth = trimspace(file(pathexpand(var.grafana_token_file)))
}
