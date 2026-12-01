# BigQuery log analysis

Cloud Logging exports logs to BigQuery through four BigQuery sinks (and a fifth sink to a central log bucket) defined in
[terraform/01-foundation/logging.tf](../terraform/01-foundation/logging.tf). Every query below ran
against the real exported data; the captured output is in
[evidence/06-bigquery-query-results.txt](evidence/06-bigquery-query-results.txt).

## Datasets and sinks

| Dataset | Sink | Filter (summary) | Main tables |
|---|---|---|---|
| `app_logs` | `app-logs-to-bigquery` | `k8s_container` logs in the `app-a` and `app-b` namespaces | `stdout`, `stderr` |
| `gke_system_logs` | `gke-logs-to-bigquery` | cluster, node, pod, control-plane and event logs | `events`, `container_googleapis_com_apiserver`, `container_googleapis_com_scheduler`, and others |
| `lb_logs` | `lb-logs-to-bigquery` | `http_load_balancer` request logs | `requests` |
| `network_logs` | `network-logs-to-bigquery` | VPC flow logs (50% sampling, 5-minute aggregation) and firewall rule logs | `compute_googleapis_com_firewall`, `compute_googleapis_com_vpc_flows` |

- Tables are partitioned (`use_partitioned_tables = true`) and expire after 14 days to limit storage cost.
- Each sink has its own writer identity with `BigQuery Data Editor` on its dataset only.
- Entries only appear for logs written after the sink exists, and the first rows take a few minutes to arrive. **VPC flow logs are much slower:** the first entry appeared about 27 minutes after flow logs were enabled, although the aggregation interval is 5 minutes ([evidence 22](evidence/22-network-logging.txt)).
- Rules created by GKE itself (`gke-*-all`, `gke-*-vms`) are not managed by this Terraform and have firewall logging off, so `network_logs` holds only the three rules defined in `firewall.tf`.
- Rows that fail to export land in `gke_system_logs.export_errors`. Check it after adding any new log source
  (see [troubleshooting.md](troubleshooting.md)).

## Schema used by the queries

The apps write one JSON line per request, which Cloud Logging stores in `jsonPayload`.

**`app_logs.stdout`** (selected columns)

| Column | Type | Meaning |
|---|---|---|
| `timestamp` | TIMESTAMP | Log time |
| `severity` | STRING | `INFO`, `WARNING` (4xx) or `ERROR` (5xx) |
| `jsonPayload.app` | STRING | `app-a` or `app-b` |
| `jsonPayload.cluster` | STRING | `gke-primary` or `gke-secondary` |
| `jsonPayload.pod` | STRING | Pod that served the request |
| `jsonPayload.method`, `.path` | STRING | HTTP method and path |
| `jsonPayload.status` | FLOAT64 | HTTP status (cast to `INT64` for display) |
| `jsonPayload.latency_ms` | FLOAT64 | Time spent inside the app |
| `resource.labels.namespace_name`, `.pod_name`, `.cluster_name` | STRING | Kubernetes location |

**`lb_logs.requests`** (selected columns)

| Column | Type | Meaning |
|---|---|---|
| `httpRequest.status` | INT64 | Status returned to the customer |
| `httpRequest.latency` | FLOAT64 | Latency in **seconds**, as the customer saw it |
| `httpRequest.requestUrl` | STRING | Requested URL |
| `resource.labels.backend_service_name` | STRING | `app-a-backend` or `app-b-backend` (empty when no backend served the request) |

**`gke_system_logs.events`** (selected columns): `jsonPayload.type` (`Normal` or `Warning`), `jsonPayload.reason`,
`jsonPayload.message`, `jsonPayload.metadata.namespace`, `resource.labels.cluster_name`.

## Sample queries

Files are in [observability/bigquery/](../observability/bigquery). Each uses `PROJECT_ID` as a placeholder.
Run them all with `scripts/run-queries.ps1 -ProjectId <PROJECT_ID>`, or paste one into the BigQuery console
after replacing the placeholder.

| File | Question it answers |
|---|---|
| `01_error_rate_over_time.sql` | How many requests and errors per minute, and what is the error rate? (rate = 5xx ÷ all requests) |
| `02_errors_by_app_severity_status.sql` | Which app fails, and with which status? |
| `03a_latency_percentiles_app.sql` | p50 / p95 / p99 latency per app, measured inside the app |
| `03b_latency_percentiles_lb.sql` | p50 / p95 / p99 latency per backend, as the customer sees it |
| `04a_top_slow_paths.sql` | Which paths are slowest? |
| `04b_top_failing_requests.sql` | Which paths return the most errors? |
| `05_pod_warning_events.sql` | Which Kubernetes warnings occurred, per cluster and namespace? (restart and crash investigation) |
| `06_per_cluster_comparison.sql` | Traffic, error rate and p95 per cluster (shows distribution and failover) |
| `07_lb_status_by_backend.sql` | Load balancer status classes per backend |
| `08_cloud_armor_decisions.sql` | What Cloud Armor decided for each request (preview and enforced), by rule and matched WAF signature |
| `11_firewall_hits.sql` | Which firewall rule allowed or denied traffic, by port and region (health checks produced about 2,000 hits per region in the first 30 minutes) |
| `12_vpc_flows_by_workload.sql` | Sampled VPC flow records into each GKE workload, by source type (load balancer, inside the VPC, external). Counts are 50% samples. |

## What the results showed

Results from the load test (about 3,900 requests; full output in the evidence file).

- **Error rate (query 01):** roughly 3–9% per minute during the test. That is expected, because the generator sends
  `/error` and `/items/99` on purpose.
- **Errors (queries 02 and 04b):** the failures are exactly the intentional ones. 500s come from `/error`
  (156 on app-a, 101 on app-b) and 404s from `/items/99` (158 on app-b).
- **Latency (queries 03a and 03b):** the median is about 2 ms inside the app and about 25 ms at the load balancer,
  but p95 is 700–1,270 ms and p99 is about 1.7–1.9 s because `/slow` sleeps 200–2000 ms on purpose. The load balancer
  figures are slightly higher than the app figures, as expected, since they include network time.
- **Slow paths (query 04a):** `/slow` on both apps (p95 about 1.9 s), then `/cpu` (about 215 ms) and `/call-b`.
- **Per cluster (query 06):** both clusters served traffic, with similar error rates and latency.
  `gke-primary` served the local generator and `gke-secondary` served the in-cluster generator.
- **Autoscaling (query 06):** `gke-secondary` shows 3 pods serving app-a, though 2 were deployed. The HPA scaled it
  from 2 to 3 under the `/cpu` load and back to 2 afterwards (confirmed with `kubectl describe hpa`).
- **Warnings (query 05):** the events are startup noise from the first minutes: NEG sync warnings while endpoints were
  being created, and readiness probe failures while new pods started. No crash loops or restarts.
- **Load balancer (query 07):** 2 requests have an empty backend name and a 4xx status. They were not served by a
  backend (the cause was not investigated). All other 4xx and 5xx entries match the intentional errors.

## Notes on running the queries

- `bq ls <dataset>` crashes on Windows in `bq` 2.1.28 (a time-formatting bug). Use `bq query` against
  `INFORMATION_SCHEMA` instead, as in `scripts/run-queries.ps1`.
- `bq query` treats text starting with `--` as a flag, so `scripts/run-queries.ps1` passes the SQL on stdin.
- BigQuery location is `US`, so queries must run in `US` (the default for these datasets).
