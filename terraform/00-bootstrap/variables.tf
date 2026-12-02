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

# Bootstrap-only
variable "state_force_destroy" {
  description = "Allow terraform destroy to delete the state bucket even if it has objects. Off: the state is irreplaceable."
  type        = bool
  default     = false
}

variable "organization_id" {
  description = "Numeric ID of the organization that should hold the SRE-Assessment folder. Pass it as TF_VAR_organization_id (it is not kept in tracked files). Null skips the folder, for accounts with no organization."
  type        = string
  default     = null
}
