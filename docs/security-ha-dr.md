# Security, high availability and disaster recovery

Each item is marked with what was done and how it was checked. Items that were not implemented are listed as such.

## High availability

| Item | Status | Evidence |
|---|---|---|
| Two clusters in two regions | Implemented | [evidence/02-clusters-nodes.txt](evidence/02-clusters-nodes.txt) |
| Multiple replicas per app per cluster (2, HPA up to 4) | Implemented | [evidence/03-workloads.txt](evidence/03-workloads.txt) |
| Zero-downtime rolling updates (`maxUnavailable: 0`), readiness and liveness probes | Configured, **rollout not tested** | `terraform/modules/workloads/main.tf` |
| PodDisruptionBudget (min 1 available) | Implemented | same |
| Pod autoscaling | Implemented and observed: the HPA scaled `app-a` in the secondary cluster from 2 to 3 pods under load, then back | `kubectl describe hpa`, [bigquery.md](bigquery.md) |
| Load balancer health checks and cross-region failover | Implemented and **tested** | below |
| Nearest-cluster routing | Implemented and observed: traffic from this machine went to `gke-primary`, traffic from inside `gke-secondary` stayed in `gke-secondary` | [evidence/05-bigquery-export.txt](evidence/05-bigquery-export.txt) |

### Failover test

Run by [scripts/failover-test.ps1](../scripts/failover-test.ps1); full output in
[evidence/08-failover-test.txt](evidence/08-failover-test.txt). The script scaled `app-a` and `app-b` in `gke-primary`
to 0 while probing the load balancer once per second.

| Measure | Result |
|---|---|
| Time until `gke-secondary` answered | **13 seconds** (this is the effective RTO for a cluster-wide app failure) |
| Failed requests | About 13 of roughly 570 requests in that minute returned 503 (about 2%), none before or after. This comes from the load balancer logs, not the probe script. |
| Time for `gke-primary` to serve again after scale-up | Pods ready in 31 s, first response 15 s after that |

The recovery time depends on the health check settings (10 s interval, 3 failures to mark a backend unhealthy).
Lowering them shortens failover but risks flapping.

**Side effect to know about.** After scaling to 0 and back, the primary NEG kept the two old pod IPs attached as
`UNHEALTHY` next to the new healthy ones, and had not detached them after several minutes. Kubernetes showed only the
new endpoints. The NEG controller refuses to sync when the endpoint count reaches zero (event
`SyncNetworkEndpointGroupFailed: endpoint count ... cannot be zero`), so it attached the new pods but did not detach
the old ones. There was no customer impact, because the load balancer does not send traffic to unhealthy endpoints.
To drain a cluster in production, prefer cordoning or removing the cluster from the backend service over scaling to
zero, and check the NEG with `gcloud compute network-endpoint-groups list-network-endpoints`.

## State handling

- **Applications are stateless.** No database, cache or queue is used, so a failover needs no data recovery.
- **Configuration** is in Git (Terraform and manifests).
- Pub/Sub, Cloud SQL and Memorystore were **not** used. If App B needed state, the plan would be Cloud SQL with a
  cross-region read replica or Memorystore per region, with the application tolerating cache loss.

## Backups and recovery

| Asset | Protection | Status |
|---|---|---|
| Terraform state | GCS bucket with versioning (old versions kept, 10 newest) and public access prevention | Implemented |
| Infrastructure | Terraform; the whole environment can be rebuilt with `scripts/apply-all.ps1` (not tested from a clean project) | Implemented, rebuild not tested |
| Container images | Artifact Registry (images can also be rebuilt from `apps/`) | Implemented |
| Logs | BigQuery tables expire after 14 days (cost control). Cloud Logging buckets keep logs per their default retention. | Implemented |
| Kubernetes objects | Defined in Terraform; no stateful data | Implemented |
| Backup for GKE | Not needed for stateless apps and adds cost | Not implemented |

**Recovery runbook (cluster lost):** the load balancer already serves from the other cluster. Recreate the cluster with
`terraform apply` in `02-clusters`, apply `03-workloads`, and the NEG is attached to the existing backend service
automatically once its pods are healthy.

## Security

| Control | Status | Notes |
|---|---|---|
| Workload Identity | Implemented, **verified by a demo workload** | Each app has its own Google service account (`app-a-runtime`, `app-b-runtime`) bound to a Kubernetes service account, with no key files. The main apps do not call Google APIs, but the `secrets-demo` Job in **both** clusters authenticated as `secrets-demo@...` through the metadata server with no key file ([evidence 12](evidence/12-secrets-workload-identity.txt)). |
| Least-privilege node identity | Implemented | Nodes run as `gke-nodes`, with only log writer, metric writer, monitoring viewer, resource metadata writer and Artifact Registry reader. |
| Least-privilege roles for Dev, Ops, SRE, CI/CD | Implemented and applied | Role sets are defined in `iam.tf` and bound to one member each for Dev, Ops and SRE (9 bindings, live policy checked). By role definition only SRE can create or delete clusters; Dev cannot, Ops can only view. `cicd-deployer` and `grafana-reader` are service accounts. Member addresses are kept in the gitignored `terraform.tfvars`. Not tested by signing in as the Dev or Ops accounts. Production would use groups and time-bound elevation for admin roles. [Evidence 13](evidence/13-iam-members.txt) |
| Container hardening | Implemented | Non-root user, read-only root filesystem, no privilege escalation, all capabilities dropped, seccomp default. |
| Network | Implemented | Custom VPC, ingress denied by default; health-check ranges, internal ranges and IAP-only SSH allowed. |
| Kubernetes API access | Implemented | API restricted to one IP (`authorized_ip_cidr`). |
| Shielded nodes | Implemented | Secure boot and integrity monitoring on. |
| Grafana access | Implemented | A read-only service account. Its key is held outside the repo and in the Terraform state, and must be deleted at teardown. The org policy blocking key creation had to be overridden for this project. |
| Secrets in Secret Manager | **Implemented as a demo** | Layer `07-security-demo`: a pod in each cluster read `demo-api-key` (HTTP 200) and was refused `demo-forbidden` (HTTP 403), because `secretAccessor` is granted on one secret only. Secrets use automatic (multi-region) replication, so the secondary can read them during a regional failure. **The main apps do not use Secret Manager**; their config is in ConfigMaps. Real apps should read secrets at startup or cache them, so a Secret Manager blip is not an outage. See decision D4. |
| Private cluster and Cloud NAT | **Not implemented** | Terraform switch exists (`enable_nat`); nodes are public. |
| Cloud Armor (WAF) | **Implemented and enforcing** | Policy `sre-armor-policy` is attached to both backend services with rules for SQL injection (1000), cross-site scripting (1010) and a 600 requests per minute per-IP limit (1020), all enforced. It ran in preview first: a 1,503-request realistic load produced zero flags. Enforced, SQL injection and XSS payloads return 403 (also over plain HTTP by IP), a 700-request burst got 611 served and 89 denied with 429, and blocked requests never reach the apps. Normal and intentional-error requests are unaffected. A shared IP (for example an office NAT) shares one limit. Denies are monitored (decision D13): three alerts (more than 5 WAF denies in 5 minutes, more than 20 rate-limit denies in 5 minutes, and denies above 5% of requests for 10 minutes) plus a dashboard panel. Costs about $0.35 a day. See decision D11 and [evidence 17](evidence/17-cloud-armor.txt). |
| Binary Authorization | **Not implemented** | |
| Alerting | Implemented | Layer `06-alerts`: load balancer 5xx above 2% (5 min), container restarts above 3 in 10 min, log export errors; one email channel. See decision D3. |
| TLS (HTTPS) | **Implemented** | Google-managed certificate for `sreassessment-demo.com` and `www.`, terminated at the global load balancer, minimum TLS 1.2, issuer Google Trust Services, 90-day certificate that renews itself. Traffic from the load balancer to the pods is plain HTTP inside Google's network. HTTP requests for the domain names are redirected (301) to HTTPS; the raw IP stays on HTTP because the certificate does not cover it (decision D10). See [evidence 16](evidence/16-https.txt). |
| Deletion protection | Implemented for three resources | `prevent_destroy` on the DNS zone, the load balancer's static IP and the state bucket. See decisions D8 and D9. |
| Network policies, Pod Security Admission | **Not implemented** | |

### Things to clean up after the assessment

- The load balancer and `/error` endpoints are public by design for the demo. Run `scripts/teardown.ps1` afterwards.
- Delete `~/.grafana/grafana-reader-key.json` and `~/.grafana/token.txt`, and revoke the Grafana service account.
- Optionally restore the org policy that blocks service account key creation.
