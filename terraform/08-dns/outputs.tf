output "zone_name" {
  value = google_dns_managed_zone.public.name
}

output "name_servers" {
  value = google_dns_managed_zone.public.name_servers
}

output "urls" {
  value = {
    apex = "http://${var.domain_name}/"
    www  = "http://www.${var.domain_name}/"
  }
}
