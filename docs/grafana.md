# Grafana dashboard

Four dashboards in Grafana Cloud (`https://earnestspaghetti54.grafana.net/`, folder "SRE Assessment"), all created by
Terraform ([terraform/05-observability](../terraform/05-observability/main.tf) and
[dashboards.tf](../terraform/05-observability/dashboards.tf)). A dropdown at the top of each one links to the others.

| Dashboard | UID | Panels | Template | Export | Screenshot |
|---|---|---|---|---|---|
| **Platform Overview** | `sre-platform` | 7 | [dashboard.json.tmpl](../observability/grafana/dashboard.json.tmpl) | [dashboard.json](../observability/grafana/dashboard.json) | [07](evidence/07-grafana-dashboard.png) |
| **Cluster health and scaling** | `sre-cluster-health` | 9 | [tmpl](../observability/grafana/dashboard-cluster-health.json.tmpl) | [json](../observability/grafana/dashboard-cluster-health.json) | [23](evidence/23-dashboard-cluster-health.png) |
| **Network and edge** | `sre-network-edge` | 7 | [tmpl](../observability/grafana/dashboard-network-edge.json.tmpl) | [json](../observability/grafana/dashboard-network-edge.json) | [23](evidence/23-dashboard-network-edge.png) |
| **Audit and control plane** | `sre-audit` | 5 | [tmpl](../observability/grafana/dashboard-audit.json.tmpl) | [json](../observability/grafana/dashboard-audit.json) | [23](evidence/23-dashboard-audit.png) |

The first section below describes the Platform Overview; the other three follow it. Proof for all 28 panels is in
[evidence 23](evidence/23-dashboards.txt), produced by `scripts/test-dashboard.ps1`, which runs every query of every panel
through the Grafana API.

## Platform Overview panels

Original panel test: [evidence/07-grafana-panel-test.txt](evidence/07-grafana-panel-test.txt) (7 panels).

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

## Cluster health and scaling (`sre-cluster-health`)

A `Cluster` drop-down (All, gke-primary, gke-secondary) filters every panel by cluster name.

| # | Panel | Source |
|---|---|---|
| 1 | Ready nodes by cluster | Monitoring `kubernetes.io/node/status_condition` (Ready, True) |
| 2 | Node CPU use (% of allocatable) | Monitoring `node/cpu/allocatable_utilization`. This is CPU **used**, not CPU **requested**, so it does not show the 88% requests pressure seen during rollouts. |
| 3 | Node memory use (% of allocatable) | Monitoring `node/memory/allocatable_utilization` |
| 4 | Node disk used | Monitoring `node/ephemeral_storage/used_bytes` |
| 5 | Pod network by namespace | Monitoring `pod/network/received_bytes_count` and `sent_bytes_count` |
| 6 | Pod startup time to ready (slowest pod) | Monitoring `pod/latencies/pod_first_ready`. A gauge reported only when pods start, so it is mostly dots. |
| 7 | HPA scaling events (last 24 hours) | BigQuery `gke_system_logs.events`; the noisy `HpaProfilePerformance` event is left out |
| 8 | Node scale-up decisions (last 7 days) | BigQuery `gke_system_logs.container_googleapis_com_cluster_autoscaler_visibility` |
| 9 | Node warning events (last 24 hours) | BigQuery `gke_system_logs.events`, kind Node, type Warning |

The load test in [evidence 23](evidence/23-dashboards.txt) drove `app-a` in gke-primary from 2 to 4 pods and back; the
events appear in panel 7 about 5 minutes later because they travel through the BigQuery export.

## Network and edge (`sre-network-edge`)

A `Cluster` drop-down filters by **backend zone** while showing cluster names (us-central1-a is gke-primary, us-east1-b is
gke-secondary). Monitoring load balancer metrics carry a `backend_scope` label with the zone. The load balancer logs in BigQuery
do not, so those panels derive the zone from the backend pod IP (`10.20.x.x` primary, `10.21.x.x` secondary). With a single
cluster selected, requests that reached no backend (Cloud Armor blocks, HTTP-to-HTTPS redirects; about 3% of requests) are not
counted, so totals are lower than with All.

| # | Panel | Source |
|---|---|---|
| 1 | Load balancer requests per second by response class | Monitoring `https/request_count` |
| 2 | Load balancer latency: customer view versus backend | Monitoring `https/total_latencies` and `backend_latencies` |
| 3 | Requests by backend and status class | BigQuery `lb_logs.requests` |
| 4 | Client TCP round-trip time (p50) | Monitoring `https/frontend_tcp_rtt` |
| 5 | Firewall rule hits per minute | BigQuery `network_logs` firewall logs |
| 6 | Packets dropped by the firewall | Monitoring `compute.googleapis.com/firewall/dropped_packets_count` (implied-deny drops the logs do not record) |
| 7 | VPC flow bytes into GKE workloads, by source type | BigQuery `network_logs` VPC flow logs (50% sampled) |

Panel 6 shows a steady 0.2 to 0.8 packets a second dropped on every node. The cause was not investigated; the nodes have public
IPs. No panel shows client IP addresses.

## Audit and control plane (`sre-audit`)

| # | Panel | Source |
|---|---|---|
| 1 | Audit activity by actor type (log scale) | BigQuery Kubernetes admin-activity audit logs. Over 99% of events are system controllers, hence the log axis. |
| 2 | Recent changes by non-system actors (last 7 days) | Same table. **User addresses are masked in the query** (first two characters and the domain). |
| 3 | Control-plane warnings and errors per hour | BigQuery apiserver, scheduler and controller-manager logs. Only `timestamp` and `severity` are read, because the apiserver table is 2.4 GB. |
| 4 | Log export errors per hour | BigQuery `gke_system_logs.export_errors`. Empty by design when there are none; the 24-hour view shows the 68 rows from the P4 incident. |
| 5 | Cloud Trace spans ingested | Monitoring `cloudtrace.googleapis.com/billing/spans_ingested` (free up to 2.5 million spans a month) |

## Cost of the BigQuery panels

All BigQuery panels together scan about 31 MB per refresh (dry-run figures in evidence 23). The new dashboards refresh every
5 minutes, and a dashboard refreshes only while it is open.

## How it is wired
1. The `grafana-reader` Google service account has read-only roles: BigQuery Data Viewer on the four log datasets,
   BigQuery Job User and Monitoring Viewer on the project ([terraform/01-foundation/iam.tf](../terraform/01-foundation/iam.tf)).
2. Grafana Cloud is outside GCP, so both data sources authenticate with a JSON key for that account. The key lives at
   `~/.grafana/grafana-reader-key.json`, outside the repository, and is also stored in the Terraform state (a private,
   versioned bucket). Delete the key at teardown.
3. Terraform creates two data sources (`BigQuery (logs)`, `Google Cloud Monitoring`), the folder and the four dashboards.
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
