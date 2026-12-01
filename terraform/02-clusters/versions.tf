terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }

  # terraform init -backend-config="bucket=<project>-tfstate" -backend-config="prefix=02-clusters"
  backend "gcs" {}
}

provider "google" {
  project               = var.project_id
  region                = var.primary_region
  user_project_override = true
  billing_project       = var.project_id
}
