output "lb_ip" {
  description = "Global static IP of the load balancer."
  value       = google_compute_global_address.lb.address
}

output "urls" {
  description = "Public endpoints (HTTP; HTTPS needs a domain and a managed certificate)."
  value = {
    app_a_root = "http://${google_compute_global_address.lb.address}/"
    app_a      = "http://${google_compute_global_address.lb.address}/a/"
    app_b      = "http://${google_compute_global_address.lb.address}/b/"
  }
}

output "backend_services" {
  value = { for k, b in google_compute_backend_service.app : k => b.name }
}
