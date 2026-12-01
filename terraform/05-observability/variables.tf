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

variable "max_rate_per_endpoint" {
  type    = number
  default = 100
}

# Observability-specific
variable "grafana_url" {
  description = "Grafana Cloud stack URL."
  type        = string
  default     = "https://earnestspaghetti54.grafana.net/"
}

variable "grafana_token_file" {
  description = "File holding a Grafana service account token (Admin). Kept outside the repo."
  type        = string
  default     = "~/.grafana/token.txt"
}

variable "grafana_gcp_key_file" {
  description = "File holding the grafana-reader service account key. Kept outside the repo and deleted at teardown."
  type        = string
  default     = "~/.grafana/grafana-reader-key.json"
}
