# Grafana dashboard

Dashboard: **SRE Assessment - Platform Overview** in Grafana Cloud (`https://earnestspaghetti54.grafana.net/`,
UID `sre-platform`). It is created entirely by Terraform
([terraform/05-observability](../terraform/05-observability/main.tf)).

- Screenshot (live data): [evidence/07-grafana-dashboard.png](evidence/07-grafana-dashboard.png)
- Export (JSON from the running dashboard): [observability/grafana/dashboard.json](../observability/grafana/dashboard.json)
- Template Terraform uses: [observability/grafana/dashboard.json.tmpl](../observability/grafana/dashboard.json.tmpl)
- Proof every panel returns data: [evidence/07-grafana-panel-test.txt](evidence/07-grafana-panel-test.txt)

## Panels

| # | Panel | Data source | Source data |
|---|---|---|---|
| 1 | Application error rate (% of requests returning 5xx) | BigQuery | `app_logs.stdout` |
| 2 | Request latency percentiles (p50 / p95 / p99) | BigQuery | `app_logs.stdout`, `jsonPayload.latency_ms` |
| 3 | Pod restart counts by namespace | Cloud Monitoring | `kubernetes.io/container/restart_count` |
| 4 | Requests per minute by cluster | BigQuery | `app_logs.stdout` |
| 5 | CPU usage by namespace | Cloud Monitoring | `kubernetes.io/container/cpu/core_usage_time` |
| 6 | Memory usage by namespace | Cloud Monitoring | `kubernetes.io/container/memory/used_bytes` |
| 7 | Cloud Armor denied requests per minute, by rule | Cloud Monitoring | log-based metric `logging.googleapis.com/user/sre_armor_decisions` (see [evidence/20-armor-monitoring.txt](evidence/20-armor-monitoring.txt)) |

A `Cluster` drop-down (All / gke-primary / gke-secondary) filters the BigQuery panels.

Panels 3, 5 and 6 use Cloud Monitoring rather than BigQuery, because Kubernetes metrics are not log exports. Panel 7 also uses Cloud Monitoring so Cloud Armor denies show up within a minute (BigQuery lags by minutes); it is empty when nothing was denied.
Panel 3 is a flat zero line when nothing restarts, which is the healthy result.

## How it is wired

1. The `grafana-reader` Google service account has read-only roles: BigQuery Data Viewer on the three log datasets,
   BigQuery Job User and Monitoring Viewer on the project ([terraform/01-foundation/iam.tf](../terraform/01-foundation/iam.tf)).
2. Grafana Cloud is outside GCP, so both data sources authenticate with a JSON key for that account. The key lives at
   `~/.grafana/grafana-reader-key.json`, outside the repository, and is also stored in the Terraform state (a private,
   versioned bucket). Delete the key at teardown.
3. Terraform creates two data sources (`BigQuery (logs)`, `Google Cloud Monitoring`), the folder and the dashboard.
   It authenticates to Grafana with a service account token read from `~/.grafana/token.txt`.

## Set-up steps for an assessor

1. Create a free Grafana Cloud stack and note its URL.
2. In Grafana: **Administration, Users and access, Service accounts**. Create a service account with the **Admin** role,
   add a token, and save it as one line in `~/.grafana/token.txt`.
3. Install the BigQuery plugin (the Terraform data source fails without it). The API call below worked and took
   1 to 2 minutes (the token is read from the file; do not paste it into a shared terminal history):
   ```powershell
   $h = @{ Authorization = "Bearer $((Get-Content ~/.grafana/token.txt -Raw).Trim())"; 'Content-Type' = 'application/json' }
   Invoke-RestMethod -Method Post -Uri "https://<stack>.grafana.net/api/plugins/grafana-bigquery-datasource/install" -Headers $h -Body '{}'
   ```
4. Create the key (requires the project to allow service account key creation, see the plan, section 1.4):
   ```powershell
   gcloud iam service-accounts keys create "$HOME\.grafana\grafana-reader-key.json" `
     --iam-account=grafana-reader@<PROJECT_ID>.iam.gserviceaccount.com
   ```
5. Apply the layer and check it:
   ```powershell
   cd terraform/05-observability
   terraform init -backend-config="bucket=<PROJECT_ID>-tfstate" -backend-config="prefix=05-observability"
   terraform apply -var-file=../terraform.tfvars -var="grafana_url=https://<stack>.grafana.net/"
   ..\..\scripts\test-dashboard.ps1 -GrafanaUrl https://<stack>.grafana.net
   ```
6. Generate traffic so the panels have data (see `observability/load-test/`). BigQuery rows appear a few minutes
   after requests are made.

## Known limitations

- Traffic during the demo was bursty (short test runs), so some lines connect across quiet minutes and p95/p99 show
  sharp rises and drops. This reflects the test traffic, not an application fault.
- The screenshot was rendered by Grafana's image renderer through the API, not captured in a browser.
- Grafana Cloud free tier limits (users, retention) were not tested beyond this dashboard.
