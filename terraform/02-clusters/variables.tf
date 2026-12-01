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
  type    = bool
  default = false
}

variable "bq_location" {
  type    = string
  default = "US"
}

variable "team_members" {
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

variable "state_force_destroy" {
  type    = bool
  default = true
}

# Cluster-specific
variable "node_machine_type" {
  type    = string
  default = "e2-medium"
}

variable "node_min_count" {
  type    = number
  default = 1
}

variable "node_max_count" {
  description = "Autoscaler ceiling per cluster; extra nodes only appear if pods cannot be scheduled."
  type        = number
  default     = 2
}

variable "use_spot_nodes" {
  description = "Spot VMs are cheaper but can be reclaimed at any time."
  type        = bool
  default     = false
}
