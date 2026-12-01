data "terraform_remote_state" "foundation" {
  backend = "gcs"

  config = {
    bucket = "${var.project_id}-tfstate"
    prefix = "01-foundation"
  }
}

locals {
  foundation = data.terraform_remote_state.foundation.outputs

  clusters = {
    primary = {
      name     = "gke-primary"
      location = var.primary_zone
    }
    secondary = {
      name     = "gke-secondary"
      location = var.secondary_zone
    }
  }
}

module "gke" {
  source   = "../modules/gke"
  for_each = local.clusters

  project_id           = var.project_id
  name                 = each.value.name
  location             = each.value.location
  network              = local.foundation.network_name
  subnetwork           = local.foundation.gke_subnets[each.key].name
  pods_range_name      = local.foundation.gke_subnets[each.key].pods_range
  services_range_name  = local.foundation.gke_subnets[each.key].service_range
  node_service_account = local.foundation.node_service_account
  node_tag             = local.foundation.node_tag
  authorized_cidr      = var.authorized_ip_cidr
  machine_type         = var.node_machine_type
  min_nodes            = var.node_min_count
  max_nodes            = var.node_max_count
  spot                 = var.use_spot_nodes
  labels               = merge(var.labels, { cluster = each.value.name })
}
