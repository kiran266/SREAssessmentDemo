# Public DNS for the registered domain (see docs/decisions.md, D8).
# The zone was created by the Cloud Domains registration wizard, so it is imported, not created.
# Its name servers are already set on the registration; recreating the zone could assign different ones.

data "terraform_remote_state" "lb" {
  backend = "gcs"

  config = {
    bucket = "${var.project_id}-tfstate"
    prefix = "04-lb"
  }
}

locals {
  zone_name = replace(var.domain_name, ".", "-")
  lb_ip     = data.terraform_remote_state.lb.outputs.lb_ip
}

import {
  to = google_dns_managed_zone.public
  id = "projects/${var.project_id}/managedZones/${local.zone_name}"
}

resource "google_dns_managed_zone" "public" {
  name        = local.zone_name
  dns_name    = "${var.domain_name}."
  description = "Public zone for the SRE assessment domain"
  visibility  = "public"
  labels      = var.labels

  dnssec_config {
    state = "on"
  }

  # Recreating the zone can assign different name servers, which would break the registered domain.
  lifecycle {
    prevent_destroy = true
  }
}

# The apex and www both reach the global load balancer's reserved static IP.
resource "google_dns_record_set" "apex" {
  managed_zone = google_dns_managed_zone.public.name
  name         = google_dns_managed_zone.public.dns_name
  type         = "A"
  ttl          = 300
  rrdatas      = [local.lb_ip]
}

resource "google_dns_record_set" "www" {
  managed_zone = google_dns_managed_zone.public.name
  name         = "www.${google_dns_managed_zone.public.dns_name}"
  type         = "A"
  ttl          = 300
  rrdatas      = [local.lb_ip]
}
