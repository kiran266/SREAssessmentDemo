variable "cluster_name" {
  description = "Name of the cluster, injected into each app so responses and logs show where they ran."
  type        = string
}

variable "image_registry" {
  description = "Artifact Registry path, for example us-central1-docker.pkg.dev/<project>/apps."
  type        = string
}

variable "image_tag" {
  type    = string
  default = "v1"
}

variable "gsa_emails" {
  description = "Google service account email per app, used for Workload Identity."
  type        = map(string)
}

variable "replicas" {
  description = "Initial replica count; the HPA manages it afterwards."
  type        = number
  default     = 2
}

variable "hpa_max_replicas" {
  type    = number
  default = 4
}

variable "cpu_target_percent" {
  type    = number
  default = 70
}
