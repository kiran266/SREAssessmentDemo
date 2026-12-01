variable "project_id" {
  type = string
}

variable "name" {
  description = "Cluster name."
  type        = string
}

variable "location" {
  description = "Zone for a zonal cluster (cheapest) or a region for a regional one."
  type        = string
}

variable "network" {
  type = string
}

variable "subnetwork" {
  type = string
}

variable "pods_range_name" {
  type = string
}

variable "services_range_name" {
  type = string
}

variable "node_service_account" {
  description = "Email of the least-privilege node service account."
  type        = string
}

variable "node_tag" {
  description = "Network tag that the firewall rules target."
  type        = string
}

variable "authorized_cidr" {
  description = "CIDR allowed to reach the Kubernetes API."
  type        = string
}

variable "machine_type" {
  type    = string
  default = "e2-medium"
}

variable "disk_size_gb" {
  type    = number
  default = 30
}

variable "min_nodes" {
  type    = number
  default = 1
}

variable "max_nodes" {
  type    = number
  default = 2
}

variable "spot" {
  description = "Use Spot VMs (cheaper but can be reclaimed)."
  type        = bool
  default     = false
}

variable "labels" {
  type    = map(string)
  default = {}
}
