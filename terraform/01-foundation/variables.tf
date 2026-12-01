# Shared variables: every layer declares the same set so one tfvars file works everywhere.

variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "primary_region" {
  type    = string
  default = "us-central1"
}

variable "primary_zone" {
  type    = string
  default = "us-central1-a"
}

variable "secondary_region" {
  type    = string
  default = "us-east1"
}

variable "secondary_zone" {
  type    = string
  default = "us-east1-b"
}

variable "authorized_ip_cidr" {
  description = "CIDR allowed to reach the Kubernetes API, for example 203.0.113.10/32."
  type        = string
  default     = ""
}

variable "enable_nat" {
  description = "Create Cloud Router and Cloud NAT (only needed for private nodes)."
  type        = bool
  default     = false
}

variable "bq_location" {
  description = "BigQuery location for the log-export datasets."
  type        = string
  default     = "US"
}

variable "team_members" {
  description = "IAM members per team (user:, group:, serviceAccount: prefixes)."
  type = object({
    dev = optional(list(string), [])
    ops = optional(list(string), [])
    sre = optional(list(string), [])
  })
  default = {}
}

variable "labels" {
  type = map(string)
  default = {
    project    = "sre-assessment"
    managed_by = "terraform"
  }
}

# Bootstrap-only (declared here so the shared tfvars file stays warning-free)
variable "state_force_destroy" {
  type    = bool
  default = true
}

# Foundation-specific
variable "app_ports" {
  description = "Container ports the load balancer health checks must reach."
  type        = list(string)
  default     = ["8080"]
}

variable "app_namespaces" {
  description = "Kubernetes namespaces whose container logs are exported as application logs."
  type        = list(string)
  default     = ["app-a", "app-b"]
}

variable "log_table_expiration_days" {
  description = "Default expiration for exported log tables, to limit BigQuery storage."
  type        = number
  default     = 14
}
