# SRE Assessment: two GKE clusters, two web apps, full observability

A new GCP project with two GKE clusters in different regions, two stateless web applications (2+ replicas each, with
autoscaling) in both, one global load balancer for nearest-cluster routing and failover, and logs and metrics
exported to BigQuery, Cloud Monitoring and a Grafana Cloud dashboard. Everything is built with Terraform.

The assessment brief is not included in this repository; the status table below follows its sections.

## The four graded items

| Graded item | Result | Where to look |
|---|---|---|
| Working cluster with accessible application endpoint | **Done and verified.** Public endpoint `https://www.sreassessment-demo.com` (HTTP requests for the domain redirect to it; `http://136.82.131.17` by IP still works), only while the environment is running. Both clusters serve it. | [evidence/04-load-balancer.txt](docs/evidence/04-load-balancer.txt), [evidence/25-v3-release.txt](docs/evidence/25-v3-release.txt) (25 verification checks passed; all 9 Terraform layers had no drift) |
| Screenshot or export of Grafana dashboard | **Done.** Four dashboards, 28 panels, all returning live data, with screenshots and JSON exports. The Platform Overview (7 panels) is the main one; the others cover cluster health and scaling, network and edge, and audit and control plane ([evidence 23](docs/evidence/23-dashboards.txt)). | [evidence/07-grafana-dashboard.png](docs/evidence/07-grafana-dashboard.png), [observability/grafana/dashboard.json](observability/grafana/dashboard.json), [docs/grafana.md](docs/grafana.md) |
| Sample BigQuery queries demonstrating log analysis | **Done.** 12 queries, each run against real data (including firewall hits and VPC flows by workload). | [observability/bigquery/](observability/bigquery), [docs/bigquery.md](docs/bigquery.md), [evidence/06-bigquery-query-results.txt](docs/evidence/06-bigquery-query-results.txt) |
| Troubleshooting scenario | **Done.** One featured incident (log export silently dropping entries) plus 41 logged issues. All were real. | [docs/troubleshooting.md](docs/troubleshooting.md) |

![Grafana dashboard](docs/evidence/07-grafana-dashboard.png)

## Review without deploying

You do not need to deploy anything to review the results. Everything below was captured from the running environment.

| What | File |
|---|---|
| Architecture diagram, traffic flow, design decisions | [docs/architecture.md](docs/architecture.md) |
| Cluster nodes, workloads, load balancer evidence | [docs/evidence/](docs/evidence) |
| BigQuery schema, queries and results | [docs/bigquery.md](docs/bigquery.md) |
| Grafana dashboard | [docs/grafana.md](docs/grafana.md) |
| Why each choice was made (decision log) | [docs/decisions.md](docs/decisions.md) |
| Failover test and HA/DR, security | [docs/security-ha-dr.md](docs/security-ha-dr.md) |
| Issues encountered and the featured incident | [docs/troubleshooting.md](docs/troubleshooting.md) |
| Cost and teardown | [docs/cost-and-teardown.md](docs/cost-and-teardown.md) |

## Run it yourself

Full steps are in [docs/setup-guide.md](docs/setup-guide.md). In short:

```powershell
cd terraform; Copy-Item terraform.tfvars.example terraform.tfvars   # set project_id and your IP
cd ..
.\scripts\apply-all.ps1 -ProjectId <PROJECT_ID> -AlertEmail <you@example.com>   # layers 00-04 and 06-08, asks before each apply
# then the Grafana layer: see docs/grafana.md
.\scripts\verify.ps1 -ProjectId <PROJECT_ID> -Domain <your-domain> -GrafanaUrl https://<stack>.grafana.net
.\scripts\teardown.ps1 -ProjectId <PROJECT_ID>         # when finished (keeps the DNS zone, the static IP and the state bucket)
```

**A clean rebuild needs a registered domain first.** Layer `08-dns` imports the DNS zone that the Cloud Domains registration wizard creates, so on an empty project it fails until you register a domain (or you remove the `import` block and let Terraform create the zone). This path has not been run from scratch.

The environment cost about $5-6 per day in its original form (estimate), plus about $0.35 a day for Cloud Armor and a few cents an hour for each extra node the autoscaler adds (both clusters have two now), plus the domain (about $12 a year). None of this was compared with the billing console; see the cost document.

## Repository layout

```
terraform/   00-bootstrap, 01-foundation, 02-clusters, 03-workloads, 04-lb, 05-observability, 06-alerts, 07-security-demo, 08-dns, modules/
apps/        app-a and app-b (FastAPI, Dockerfiles)
observability/  bigquery/*.sql, grafana/dashboard*.json(.tmpl) (four dashboards), load-test/ (load generator and rollout-probe.yaml)
scripts/     build-push, apply-all, verify, run-queries, test-dashboard, failover-test, teardown
docs/        architecture, setup-guide, bigquery, grafana, security-ha-dr, decisions, troubleshooting, cost-and-teardown, presentation-guide, evidence/
```

## Status against the problem statement

Legend: **Verified** = built and checked in the running environment. **Built, not verified** = in code but not
exercised. **Documented only** = described, not built. **Not done** = left out.

### 1. Project structure and governance

| Item | Status | Notes |
|---|---|---|
| New GCP project | Verified | `sre-assessment-516401-d6`, under an organization |
| Resource hierarchy (Folder, Project) | **Verified** | Organization, then the `SRE-Assessment` folder (Terraform, `00-bootstrap`), then the project. The project was moved in with `scripts/move-project-to-folder.ps1`; effective org policies were identical before and after. See [evidence/24-resource-hierarchy.txt](docs/evidence/24-resource-hierarchy.txt) and D17. |
| IAM roles for Dev, Ops, SRE, CI/CD | **Verified** | One member per Dev, Ops and SRE role set is bound (9 bindings, live policy checked); only SRE can create or delete clusters. CI/CD is the `cicd-deployer` service account. Not tested by signing in as the Dev or Ops accounts. See [evidence/13-iam-members.txt](docs/evidence/13-iam-members.txt) |
| VPC with segregated subnets | Verified | `sre-vpc`: two GKE subnets and an `ops-subnet`, with pod and service ranges |
| Central logging sinks | Verified | Four sinks to BigQuery (app, GKE system, load balancer, and network: VPC flow and firewall logs) and a central log bucket `sre-central-logs` (30 days) holding audit logs and WARNING+ entries. See decision D15. |
| Central Monitoring sink / alert policies | **Verified** | Six alert policies and an email channel (`06-alerts`): three for the platform ([evidence 11](docs/evidence/11-alerts.txt)) and three for Cloud Armor denies, which were triggered and observed ([evidence 20](docs/evidence/20-armor-monitoring.txt)). A redacted screenshot confirms delivery of at least one Cloud Armor alert email ([evidence 26](docs/evidence/26-cloud-alert-email-redacted.png)); it does not confirm delivery for every policy. |
| Shared VPC | Documented only | Needs an organization-level network project |
| Private Service Access | Not done, on purpose | PSA only serves managed services such as Cloud SQL or Memorystore, and none are used. Private Google Access (the feature that lets nodes reach Google APIs privately) is on for all subnets. See [architecture](docs/architecture.md) and D15. |
| Cloud NAT | Built, not deployed (decision D15) | `enable_nat` switch, off. Nodes are public and would not use it; private nodes would mean recreating both clusters. |
| Firewall rules | Verified | Health checks, internal traffic and IAP-only SSH. All three rules log to Cloud Logging and BigQuery (`network_logs`). |

### 2. GKE clusters

| Item | Status | Notes |
|---|---|---|
| Two clusters in two regions | Verified | `gke-primary` (`us-central1-a`) and `gke-secondary` (`us-east1-b`), Standard zonal |
| General-purpose node pool | Verified | 1 `e2-medium` node each, autoscaling 1-2 |
| Separate system node pool | Not done | One pool only |
| VPC-native, dedicated subnet per cluster | Verified | Alias IP secondary ranges |
| Cloud DNS | **Verified** (public zone) | Zone `sreassessment-demo-com` with DNSSEC on, managed in Terraform (`08-dns`). No private zone. See [evidence/14-dns.txt](docs/evidence/14-dns.txt) |
| Internal load balancers | Not done | No east-west load balancer needed |

### 3. Application deployment

| Item | Status | Notes |
|---|---|---|
| Two stateless apps, multiple pods, both clusters | Verified | 2 replicas of each app in each cluster |
| ConfigMaps | Verified | |
| Secrets via Secret Manager | **Verified, demo workload and App A** | A pod in each cluster reads one secret with no key and is refused another. App A (v3, both clusters) also reads `app-a-api-token` at startup through Workload Identity; `/config-check` reports status only (loaded, version 1, length 32). The value is read but nothing uses it, and App B does not use Secret Manager. See [evidence/12-secrets-workload-identity.txt](docs/evidence/12-secrets-workload-identity.txt) |
| HPA | Verified | Observed scaling 2 to 3 pods and back under load |
| App B uses Pub/Sub, Cloud SQL or Memorystore | Not done | App B is stateless without a backend |
| Multi-cluster Ingress / Services | Documented only | A Terraform-built global LB with a NEG from each cluster is used instead; see [architecture.md](docs/architecture.md) |
| Service mesh (mTLS, canaries) | Not done | Optional in the brief |

### 4. Customer traffic flow

| Item | Status | Notes |
|---|---|---|
| Cloud DNS, domain | **Verified** | `sreassessment-demo.com` and `www.` resolve to the load balancer IP, over HTTP and HTTPS. |
| Global load balancer, URI routing, nearest-cluster | Verified | |
| SSL termination at the edge | **Verified** | Google-managed certificate, TLS 1.2 and above, terminated at the global load balancer. See [evidence/16-https.txt](docs/evidence/16-https.txt). HTTP requests for the domain names get a 301 redirect to HTTPS; the raw IP is still served over HTTP. |
| Cloud Armor | **Verified, enforcing** | Policy attached to both backends. SQL injection and XSS payloads get 403, and bursts above 600 requests a minute from one IP get 429. Blocked requests never reach the apps. See [evidence/17-cloud-armor.txt](docs/evidence/17-cloud-armor.txt) |
| Health-check failover | Verified | Failover test: 13 s |

### 5. Observability

| Item | Status | Notes |
|---|---|---|
| Container, load balancer logs in Cloud Logging | Verified | |
| GKE control-plane and node logs exported | Verified | `gke_system_logs` |
| Export to BigQuery (app and GKE logs) | Verified | |
| Cloud Monitoring metrics (node health, CPU, memory, restarts, load balancer, firewall drops) | **Verified** | Charted on the Platform, Cluster health and Network dashboards; every panel tested through the Grafana API ([evidence 23](docs/evidence/23-dashboards.txt)) |
| HPA scaling events | **Verified, with a live test** | Table on the Cluster health dashboard from the BigQuery event export. A load test drove `app-a` from 2 to 4 pods and back (2 events, in BigQuery about 5 minutes later). |
| Ingress, load balancer, firewall and VPC flow logs on dashboards | **Verified** | Network and edge dashboard; no client IPs are shown. Flow logs reach BigQuery slowly (the first entry took about 27 minutes). |
| Audit and control-plane view | **Verified** | Audit and control plane dashboard; user addresses masked in the query |
| Grafana dashboard with at least 4 panels | Verified | 28 panels over four dashboards (the Platform Overview alone has 7, the 7th showing Cloud Armor denies) |
| Cloud Trace | **Verified in both clusters** | Both apps are instrumented (OpenTelemetry) and traces reach Cloud Trace with the app-a to app-b hop. Spans carry the cluster, pod, service and version (v3, [evidence 25](docs/evidence/25-v3-release.txt)). The v1 to v2 rollouts were measured at 2 of 2,454 and 7 of 2,568 failed requests, so they were **not zero-downtime**; the v2 to v3 rollouts failed 0 of 2,697 and 0 of 2,718, see below. See [evidence 18](docs/evidence/18-cloud-trace-canary.txt) and [evidence 19](docs/evidence/19-cloud-trace-primary-rollout.txt) |
| Cloud Profiler | **Profiles captured for both apps** | Redacted screenshots show CPU profiles for App A (109 profiles; version filter is “All versions”) and App B (108 profiles; filtered to `v3`) ([App A](docs/evidence/26-profiler-app-a-redacted.png), [App B](docs/evidence/26-profiler-app-b-redacted.png)). App A's screenshot does not establish that those profiles are v3-only. The agents run in both apps in both clusters; API-call evidence is in [evidence 25](docs/evidence/25-v3-release.txt). |
| Startup probe, zero-downtime rollout | **Measured, 2 rollouts** | v2 to v3 rolled with `maxUnavailable: 0`, the 10 s preStop drain and a new startupProbe: 0 of 2,697 (secondary) and 0 of 2,718 (primary) probe requests failed. One rollout per cluster, so about 0.11% is the 95% upper bound; this is not a guarantee. |
| Error Reporting | Verified | Groups the apps' tracebacks automatically, with no code changes |
| Prometheus, uptime checks, service mesh telemetry | Not done | Managed Prometheus is on at the cluster level, but nothing uses it |

### 6. High availability and disaster recovery

| Item | Status | Notes |
|---|---|---|
| Cross-region redundancy, automatic failover | Verified | [security-ha-dr.md](docs/security-ha-dr.md) |
| State handling, backups | Documented | The apps are stateless; Terraform state is versioned |

### 7. Security

| Item | Status | Notes |
|---|---|---|
| Workload Identity | **Verified, demo workload and App A** | Key-less secret access from both clusters; App A uses it to read one secret at startup |
| Secret Manager | Verified for a demo workload | [evidence 12](docs/evidence/12-secrets-workload-identity.txt) |
| Private GKE clusters | Not done | |
| Cloud Armor | Verified, enforcing | [evidence 17](docs/evidence/17-cloud-armor.txt) |
| Binary Authorization | Not done | |
| Least-privilege node identity, hardened containers, restricted API access | Verified | |

### 8. Deliverables

| Item | Status |
|---|---|
| Terraform for the whole setup | Verified layer by layer, and all nine layers show no drift; **not re-run from a clean project** (layer 08 needs a registered domain first) |
| Architecture diagram | Done |
| Step-by-step setup instructions | Done (see the note in the guide) |
| BigQuery schema and sample queries | Done |
| Design decisions and rationale | Done |

## Known limitations

- The raw IP (`http://136.82.131.17`) is still plain HTTP, because the certificate covers only the domain names. Cloud Armor enforces a per-IP limit of 600 requests a minute, so a load test above about 500 a minute from one IP gets 429s. Cloud Armor denies are monitored by three alerts and a dashboard panel (see the alert row in section 1). Evidence confirms delivery of at least one Cloud Armor alert email, not delivery for every policy.
- Nodes are public, with the Kubernetes API limited to one IP.
- The v1 to v2 rollout was not zero-downtime: the probe saw 2 of 2,454 failed requests on the secondary and 7 of 2,568 on the primary (see [evidence 18](docs/evidence/18-cloud-trace-canary.txt) and [19](docs/evidence/19-cloud-trace-primary-rollout.txt)). The v2 to v3 rollouts failed none of about 2,700 requests each ([evidence 25](docs/evidence/25-v3-release.txt)), but that is one rollout per cluster, and during each the HPA briefly scaled app-a up because v3 starts with a CPU burst.
- The Dev and Ops IAM members were checked by role definition and the live policy, not by signing in as them.
- The clusters are zonal, so a zone failure takes that cluster down. Each started with one node; the autoscaler has added a second in both, and they are not removed immediately.
- The load was synthetic and low (about 1,000 requests a minute at peak); results show behaviour, not capacity.
- `apply-all.ps1` and `teardown.ps1` have not been run end to end. In particular, teardown is **not validated** against a complete fresh deployment: the full lifecycle includes manual Grafana, Secret Manager and domain/DNS steps, and there was not enough time to run and verify the full setup-and-cleanup sequence. Review [cost-and-teardown.md](docs/cost-and-teardown.md) before relying on the script; verify remaining resources and billing after cleanup.
- Git: `main` at `e263b2b` is pushed to `origin/main`; the repository is **public** and accessible anonymously. The assessor can clone without an invitation. Only `main` was pushed; tags and local `refs/agents/*` were not pushed. Public visibility exposes the pushed history, not just the current files (see decisions D19 and D21).
- Cost figures are estimates and were not compared against the billing console.
