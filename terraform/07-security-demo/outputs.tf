output "google_service_account" {
  value = google_service_account.demo.email
}

output "read_proof_logs" {
  description = "Commands that print the proof from each cluster."
  value = {
    primary   = "kubectl --context primary -n ${local.ksa_namespace} logs job/secrets-demo"
    secondary = "kubectl --context secondary -n ${local.ksa_namespace} logs job/secrets-demo"
  }
}
