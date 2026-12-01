output "services" {
  description = "Service and NEG names per app, consumed by the load balancer layer."
  value = {
    for k, s in kubernetes_service_v1.app : k => {
      namespace = s.metadata[0].namespace
      service   = s.metadata[0].name
      neg_name  = "${k}-neg"
    }
  }
}
