# A central, longer-lived log bucket for what matters most: audit logs and anything at WARNING or above.
# Routine container logs stay in the BigQuery exports (logging.tf) to avoid storing everything twice.
locals {
  central_log_retention_days = 30
}

resource "google_logging_project_bucket_config" "central" {
  project        = var.project_id
  location       = "global"
  bucket_id      = "sre-central-logs"
  retention_days = local.central_log_retention_days
  description    = "Audit logs and WARNING+ logs, kept ${local.central_log_retention_days} days"

  depends_on = [google_project_service.apis]
}

# The destination bucket is in the same project, so no extra writer permission is needed.
resource "google_logging_project_sink" "central" {
  name        = "central-logs-to-bucket"
  destination = "logging.googleapis.com/${google_logging_project_bucket_config.central.id}"
  filter      = "logName:\"cloudaudit.googleapis.com\" OR severity>=WARNING"
}
