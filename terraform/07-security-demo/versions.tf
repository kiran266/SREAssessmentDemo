terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.35"
    }
  }

  # terraform init -backend-config="bucket=<project>-tfstate" -backend-config="prefix=07-security-demo"
  backend "gcs" {}
}

provider "google" {
  project               = var.project_id
  region                = var.primary_region
  user_project_override = true
  billing_project       = var.project_id
}

data "google_client_config" "default" {}

data "google_container_cluster" "primary" {
  name     = "gke-primary"
  location = var.primary_zone
}

data "google_container_cluster" "secondary" {
  name     = "gke-secondary"
  location = var.secondary_zone
}

provider "kubernetes" {
  alias                  = "primary"
  host                   = "https://${data.google_container_cluster.primary.endpoint}"
  token                  = data.google_client_config.default.access_token
  cluster_ca_certificate = base64decode(data.google_container_cluster.primary.master_auth[0].cluster_ca_certificate)
}

provider "kubernetes" {
  alias                  = "secondary"
  host                   = "https://${data.google_container_cluster.secondary.endpoint}"
  token                  = data.google_client_config.default.access_token
  cluster_ca_certificate = base64decode(data.google_container_cluster.secondary.master_auth[0].cluster_ca_certificate)
}
