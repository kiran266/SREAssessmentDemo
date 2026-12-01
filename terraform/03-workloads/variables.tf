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

# Workload-specific
variable "image_tag" {
  description = "Tag of the app images pushed by scripts/build-push.ps1."
  type        = string
  default     = "v1"
}

variable "replicas" {
  type    = number
  default = 2
}

# Tracing (see docs/decisions.md, D12)
variable "tracing_enabled" {
  description = "Send the tracing settings to the apps. Images before v2 ignore them."
  type        = bool
  default     = true
}

variable "trace_sample_ratio" {
  description = "Fraction of requests traced (0 to 1). 0.25 keeps a constant 1,000 requests a minute well inside the free tier."
  type        = number
  default     = 0.25
}

variable "image_tag_secondary" {
  description = "Image tag for the secondary cluster only, to roll a new version there first (canary). Null = same as image_tag. Currently v2: the secondary runs the traced images while the primary is still on v1 (decision D12)."
  type        = string
  default     = "v2"
}

variable "pre_stop_drain_seconds" {
  description = "preStop drain for the secondary cluster's pods (see modules/workloads). 0 disables it."
  type        = number
  default     = 10
}

variable "pre_stop_drain_seconds_primary" {
  description = "preStop drain for the primary cluster's pods. Kept at 0 until the primary is rolled, so the canary does not touch it."
  type        = number
  default     = 0
}