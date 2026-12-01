output "clusters" {
  description = "Cluster names, locations and the command to fetch credentials."
  value = {
    for k, m in module.gke : k => {
      name                    = m.name
      location                = m.location
      endpoint                = m.endpoint
      get_credentials_command = m.get_credentials_command
    }
  }
}
