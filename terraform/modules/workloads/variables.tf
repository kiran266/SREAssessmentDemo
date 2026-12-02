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

variable "project_id" {
  description = "GCP project ID; used as GOOGLE_CLOUD_PROJECT so traces and log entries reference the right project."
  type        = string
  default     = ""
}

variable "tracing_enabled" {
  description = "Put the tracing settings in each app's ConfigMap. Only images built with tracing (v2 and later) act on them; v1 ignores them."
  type        = bool
  default     = false
}

variable "trace_sample_ratio" {
  description = "Fraction of requests traced (0 to 1)."
  type        = number
  default     = 0.25
}

variable "pre_stop_drain_seconds" {
  description = "Seconds a pod sleeps in a preStop hook before SIGTERM, so the load balancer stops routing to it first. 0 = no hook. Must stay below terminationGracePeriodSeconds (30)."
  type        = number
  default     = 0
}
variable "v3_features_enabled" {
  description = "Turns on everything the v3 images need: a startupProbe, Cloud Profiler, and (App A) the Secret Manager secret name. Off = the pod spec stays as it was for v2."
  type        = bool
  default     = false
}