locals {
  subnets = {
    primary = {
      name         = "gke-primary-subnet"
      region       = var.primary_region
      cidr         = "10.10.0.0/20"
      pods_name    = "pods"
      pods_cidr    = "10.20.0.0/16"
      service_name = "services"
      service_cidr = "10.30.0.0/20"
    }
    secondary = {
      name         = "gke-secondary-subnet"
      region       = var.secondary_region
      cidr         = "10.11.0.0/20"
      pods_name    = "pods"
      pods_cidr    = "10.21.0.0/16"
      service_name = "services"
      service_cidr = "10.31.0.0/20"
    }
  }

  ops_subnet_cidr = "10.12.0.0/24"

  internal_ranges = concat(
    [for s in local.subnets : s.cidr],
    [for s in local.subnets : s.pods_cidr],
    [for s in local.subnets : s.service_cidr],
    [local.ops_subnet_cidr],
  )
}

resource "google_compute_network" "vpc" {
  name                    = "sre-vpc"
  auto_create_subnetworks = false
  routing_mode            = "GLOBAL"

  depends_on = [google_project_service.apis]
}

# VPC-native GKE subnets with secondary ranges for pods and services (alias IPs).
resource "google_compute_subnetwork" "gke" {
  for_each = local.subnets

  name                     = each.value.name
  region                   = each.value.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = each.value.cidr
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_5_MIN"
    flow_sampling        = 0.5
    metadata             = "INCLUDE_ALL_METADATA"
  }

  secondary_ip_range {
    range_name    = each.value.pods_name
    ip_cidr_range = each.value.pods_cidr
  }

  secondary_ip_range {
    range_name    = each.value.service_name
    ip_cidr_range = each.value.service_cidr
  }
}

# Segregated subnet for monitoring and operations tooling.
resource "google_compute_subnetwork" "ops" {
  name                     = "ops-subnet"
  region                   = var.primary_region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = local.ops_subnet_cidr
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_5_MIN"
    flow_sampling        = 0.5
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

# Optional egress for private nodes.
resource "google_compute_router" "nat" {
  for_each = var.enable_nat ? local.subnets : {}

  name    = "sre-router-${each.key}"
  region  = each.value.region
  network = google_compute_network.vpc.id
}

resource "google_compute_router_nat" "nat" {
  for_each = var.enable_nat ? local.subnets : {}

  name                               = "sre-nat-${each.key}"
  region                             = each.value.region
  router                             = google_compute_router.nat[each.key].name
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
}
