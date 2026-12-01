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
  type    = string
  default = ""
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

variable "node_machine_type" {
  type    = string
  default = "e2-medium"
}

variable "node_min_count" {
  type    = number
  default = 1
}

variable "node_max_count" {
  type    = number
  default = 2
}

variable "use_spot_nodes" {
  type    = bool
  default = false
}

variable "image_tag" {
  type    = string
  default = "v1"
}

variable "replicas" {
  type    = number
  default = 2
}

# Load-balancer-specific
variable "max_rate_per_endpoint" {
  description = "Requests per second a single pod endpoint is considered able to serve."
  type        = number
  default     = 100
}

# HTTPS (see docs/decisions.md, D10)
variable "enable_https" {
  description = "Add a Google-managed certificate and a port-443 listener. Port 80 is not changed by this switch."
  type        = bool
  default     = true
}

variable "domain_name" {
  description = "Registered domain (layer 08-dns). The certificate covers this name and www."
  type        = string
  default     = "sreassessment-demo.com"
}

variable "redirect_http_to_https" {
  description = "Redirect HTTP requests for the domain names to HTTPS (301). Requests by IP are still served over HTTP. Turn on only after HTTPS works."
  type        = bool
  default     = true
}

# Cloud Armor (see docs/decisions.md, D11)
variable "enable_armor" {
  description = "Create the Cloud Armor policy and attach it to both backend services. Costs about $0.35 a day."
  type        = bool
  default     = true
}

variable "armor_enforce" {
  description = "false = the SQL injection, XSS and rate-limit rules only log what they would block (preview); true = they block."
  type        = bool
  default     = true
}