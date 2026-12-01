terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.35"
    }
  }
}

variable "cluster_name" { type = string }
variable "namespace" { type = string }
variable "ksa_name" { type = string }
variable "gsa_email" { type = string }
variable "project_id" { type = string }
variable "allowed" { type = string }
variable "forbidden" { type = string }

variable "image" {
  type    = string
  default = "curlimages/curl:8.10.1"
}

resource "kubernetes_namespace_v1" "demo" {
  metadata {
    name = var.namespace
  }
}

resource "kubernetes_service_account_v1" "demo" {
  metadata {
    name      = var.ksa_name
    namespace = kubernetes_namespace_v1.demo.metadata[0].name
    annotations = {
      "iam.gke.io/gcp-service-account" = var.gsa_email
    }
  }
}

# One-shot proof. Retries the allowed read because a new IAM binding can take a couple of minutes to apply.
resource "kubernetes_job_v1" "proof" {
  metadata {
    name      = "secrets-demo"
    namespace = kubernetes_namespace_v1.demo.metadata[0].name
  }

  wait_for_completion = false

  spec {
    backoff_limit = 0

    template {
      metadata {
        labels = { app = "secrets-demo" }
      }

      spec {
        service_account_name = kubernetes_service_account_v1.demo.metadata[0].name
        restart_policy       = "Never"

        container {
          name    = "proof"
          image   = var.image
          command = ["/bin/sh", "-c"]
          args    = [local.script]

          env {
            name  = "CLUSTER"
            value = var.cluster_name
          }
          env {
            name  = "PROJECT"
            value = var.project_id
          }
          env {
            name  = "ALLOWED"
            value = var.allowed
          }
          env {
            name  = "FORBIDDEN"
            value = var.forbidden
          }

          resources {
            requests = {
              cpu    = "10m"
              memory = "16Mi"
            }
            limits = {
              memory = "64Mi"
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_service_account_v1.demo]
}

locals {
  # \r is removed so the script runs the same whether this file has LF or CRLF line endings (Windows checkouts).
  script = replace(<<-EOT
            MD=http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default
            echo "cluster:             $CLUSTER"
            echo "identity (metadata): $(curl -s -H 'Metadata-Flavor: Google' $MD/email)"
            TOKEN=$(curl -s -H 'Metadata-Flavor: Google' $MD/token | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')
            [ -n "$TOKEN" ] && echo "token from metadata server: obtained (not printed)" || echo "token from metadata server: FAILED"
            API=https://secretmanager.googleapis.com/v1/projects/$PROJECT/secrets
            for i in 1 2 3 4 5 6 7 8 9 10; do
              CODE=$(curl -s -o /tmp/allowed.json -w '%%{http_code}' -H "Authorization: Bearer $TOKEN" $API/$ALLOWED/versions/latest:access)
              [ "$CODE" = "200" ] && break
              echo "attempt $i: HTTP $CODE, waiting for IAM to propagate"; sleep 15
            done
            echo "read $ALLOWED: HTTP $CODE (expected 200); payload bytes: $(wc -c < /tmp/allowed.json)"
            CODE2=$(curl -s -o /dev/null -w '%%{http_code}' -H "Authorization: Bearer $TOKEN" $API/$FORBIDDEN/versions/latest:access)
            echo "read $FORBIDDEN: HTTP $CODE2 (expected 403)"
            if [ -n "$GOOGLE_APPLICATION_CREDENTIALS" ]; then echo "key file env var: PRESENT"; else echo "key file env var: none"; fi
            if [ "$CODE" = "200" ] && [ "$CODE2" = "403" ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
          EOT
  , "\r", "")
}
