output "lb_ip" {
  description = "Global static IP of the load balancer."
  value       = google_compute_global_address.lb.address
}

output "urls" {
  description = "Public endpoints by IP (HTTP). Domain and HTTPS URLs are in https_urls."
  value = {
    app_a_root = "http://${google_compute_global_address.lb.address}/"
    app_a      = "http://${google_compute_global_address.lb.address}/a/"
    app_b      = "http://${google_compute_global_address.lb.address}/b/"
  }
}

output "backend_services" {
  value = { for k, b in google_compute_backend_service.app : k => b.name }
}

output "https_urls" {
  description = "HTTPS endpoints by domain name (empty when enable_https is false). The certificate must be ACTIVE first."
  value       = { for d in local.https_domains : d => "https://${d}/" }
}

output "certificate_name" {
  description = "Check status with: gcloud compute ssl-certificates describe <name> --global"
  value       = local.https_enabled ? google_compute_managed_ssl_certificate.app[0].name : null
}

output "armor_policy" {
  description = "Cloud Armor policy attached to the backend services (null when enable_armor is false)."
  value       = local.armor_enabled ? google_compute_security_policy.app[0].name : null
}