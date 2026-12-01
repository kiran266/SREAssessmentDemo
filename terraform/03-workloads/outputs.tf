output "services" {
  description = "Service and NEG names per cluster; the load balancer layer looks the NEGs up by these names."
  value = {
    primary   = module.workloads_primary.services
    secondary = module.workloads_secondary.services
  }
}

output "app_service_accounts" {
  value = { for k, sa in google_service_account.app : k => sa.email }
}
