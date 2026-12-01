# Custom-mode VPCs have no default rules, so ingress is denied unless allowed here.
# GKE adds its own node-to-control-plane rules automatically.

locals {
  node_tag = "gke-node"
}

resource "google_compute_firewall" "allow_health_checks" {
  name        = "sre-allow-lb-health-checks"
  network     = google_compute_network.vpc.name
  description = "Google load balancer and health check ranges to GKE nodes and pods"
  direction   = "INGRESS"
  priority    = 1000

  source_ranges = ["130.211.0.0/22", "35.191.0.0/16"]
  target_tags   = [local.node_tag]

  allow {
    protocol = "tcp"
    ports    = var.app_ports
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_firewall" "allow_internal" {
  name        = "sre-allow-internal"
  network     = google_compute_network.vpc.name
  description = "Traffic between nodes, pods and services inside the VPC"
  direction   = "INGRESS"
  priority    = 1000

  source_ranges = local.internal_ranges

  allow {
    protocol = "tcp"
  }

  allow {
    protocol = "udp"
  }

  allow {
    protocol = "icmp"
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_firewall" "allow_iap_ssh" {
  name        = "sre-allow-iap-ssh"
  network     = google_compute_network.vpc.name
  description = "SSH to nodes only through Identity-Aware Proxy"
  direction   = "INGRESS"
  priority    = 1000

  source_ranges = ["35.235.240.0/20"]
  target_tags   = [local.node_tag]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}
