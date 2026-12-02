# Security, high availability and disaster recovery

Each item is marked with what was done and how it was checked. Items that were not implemented are listed as such.

## High availability

| Item | Status | Evidence |
|---|---|---|
| Two clusters in two regions | Implemented | [evidence/02-clusters-nodes.txt](evidence/02-clusters-nodes.txt) |
| Multiple replicas per app per cluster (2, HPA up to 4) | Implemented | [evidence/03-workloads.txt](evidence/03-workloads.txt) |
| Rolling updates (`maxUnavailable: 0`), readiness, liveness and startup probes, and a 10-second `preStop` drain | Configured and **measured twice.** v1 to v2 was **not zero-downtime**: 2 of 2,454 probe requests failed on the secondary (0.08%) and 7 of 2,568 on the primary (0.27%), mostly around old pods without the drain hook being killed. v2 to v3, with the drain already on the old pods: **0 of 2,697 and 0 of 2,718 failed**. That is one rollout per cluster (about 0.11% upper bound at 95% confidence), not a guarantee. | [evidence 18](evidence/18-cloud-trace-canary.txt), [19](evidence/19-cloud-trace-primary-rollout.txt), [25](evidence/25-v3-release.txt), decisions D12 and D18 |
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

## State, backups and recovery

The problem statement leaves "state handled via" and "backups" to be defined. This is the definition: what state exists, where it
lives, how it is protected, how it is restored, and what is **not** covered. Targets marked *estimate* were not timed.

### What state exists
| State | Where | Protection | Restore | Loss tolerance |
|---|---|---|---|---|
| **Application data** | None. Both apps are stateless (no database, cache or queue). | Not needed | Not needed | A failover needs no data recovery |
| **Kubernetes objects** | Defined in Terraform (`03-workloads`, modules) | Code in Git, state in GCS | `terraform apply` in `02-clusters` then `03-workloads` | Whole cluster is rebuildable |
| **Terraform state, layers 01 to 08** | GCS bucket `<project>-tfstate` (single region `us-central1`) | Object versioning (10 newest archived versions kept), public access prevention, `prevent_destroy`, `force_destroy = false` | Restore an older object version (`gcloud storage ls -a gs://<bucket>/<prefix>/` then copy the generation back) | Last successful apply. Not copied to a second region. |
| **Terraform state, layer 00 (the bucket itself)** | **Local file on the operator's machine** (`terraform/00-bootstrap/terraform.tfstate`, gitignored) | **None.** This is the weakest backup in the project. | If lost: re-create the local state with `terraform import google_storage_bucket.tfstate <project>-tfstate`, then plan to confirm no changes. The bucket and the other layers' state are not affected. | Re-creatable in minutes |
| **Container images** | Artifact Registry, `us-central1`, tags `v1`, `v2` and `v3` | None beyond the registry | Rebuild and push from `apps/` with `scripts/build-push.ps1` | Rebuildable |
| **Logs** | BigQuery datasets `app_logs`, `gke_system_logs`, `lb_logs` (location `US`), tables expire after 14 days (cost control) | Deliberate retention limit | Not restorable beyond retention. BigQuery's time travel may help for recently deleted tables (default window, not verified for these datasets). | Logs older than 14 days are intentionally gone |
| **Secrets** | Secret Manager, automatic (multi-region) replication. Only placeholder demo values exist. | Replication; accessor role on one secret only | Real secrets would have to be re-entered; Secret Manager keeps versions but there is no export | No real secrets today |
| **DNS and the static IP** | Cloud DNS zone and the reserved load balancer IP, in Terraform | `prevent_destroy` on both (decisions D8 and D9) | If a zone is ever recreated it may get different name servers; update them on the domain registration | Protected against accidental destroy |
| **Dashboards** | Grafana Cloud (external SaaS); definition in Git and Terraform | Code in Git | `terraform apply` in `05-observability` with a new token | Rebuildable |

### Out-of-band assets (not in Terraform, so not rebuildable from code)
The project, its billing link and its place in the `SRE-Assessment` folder (moved in with a script; the folder itself is in Terraform); the organization policy override for service account key creation; the budget and alert;
the Cloud Domains registration (auto-renew on, transfer lock on); the Grafana Cloud stack and its service account token and key
(kept in `~/.grafana` outside the repository); the operator's `terraform.tfvars` (gitignored). Each of these must be re-created by
hand or re-entered. They are listed in [setup-guide.md](setup-guide.md).

### Objectives
| Scenario | Measured or estimated | Basis |
|---|---|---|
| Customer-facing recovery when one cluster's apps fail | **13 s** to first response from the survivor, about 2% of requests failed in that minute | Measured (failover test above) |
| Recreate a lost cluster and its workloads | About 10 to 15 minutes | *Estimate*, not timed on the final code |
| Application RPO | 0 (stateless) | By design |
| Log RPO | Minutes (export latency); retention 14 days | By design |
| Infrastructure RPO | The last successful `terraform apply` | State versioning |

### Recovery runbook
| Event | What happens | What to do |
|---|---|---|
| One cluster or region is down | The load balancer stops sending traffic to its unhealthy endpoints within about 30 s and the other cluster serves everything | Recreate it: `terraform apply` in `02-clusters`, then `03-workloads`. Its NEGs rejoin the backend service once pods are healthy. **Capacity caveat:** one cluster must carry the full load (HPA up to 4 pods per app, nodes 1 to 2); this was not load-tested at full capacity. |
| Bad release | Users see errors on the new version | Set `image_tag` back to the previous tag (`v2` and `v1` are kept in the registry; with `v2` also set both `v3_features_enabled` variables to false) and apply `03-workloads` (about 90 seconds per cluster; the last two rollouts dropped no probe requests, see above) |
| Terraform state corrupted or overwritten | `plan` shows unexpected changes | Restore the previous object version of that layer's state from the versioned bucket |
| State bucket deleted | Blocked by `prevent_destroy` and `force_destroy = false`; only a deliberate manual action can delete it | Re-create it with layer `00-bootstrap`, then re-import each layer's resources. This is slow and error-prone, so take a copy of the state periodically (see below). |
| Local layer-00 state lost | Layer 00 shows the bucket as new | `terraform import google_storage_bucket.tfstate <project>-tfstate` |
| DNS zone or static IP removed | The domain stops resolving, or the IP changes | They are protected; if it happens, recreate them and update the domain's name servers and any record that held the old IP |
| Secret deleted | The workload cannot read it | Re-create it and re-enter the value |
| Image registry lost | New pods cannot pull | Re-run `scripts/build-push.ps1`; running pods are unaffected |

**Periodic state copy (manual, not scheduled):** `gcloud storage cp -r gs://<project>-tfstate gs://<other-bucket-in-another-region>/` or to a
local folder, after any major change. Nothing runs this automatically.

### Not covered, on purpose
- **Backup for GKE** is not used: the apps hold no state, and it is billed per protected pod.
- **No cross-region copy** of the state bucket, the images or the logs.
- **Zonal clusters:** each region is one zone, so a zone failure takes that cluster down. Regional clusters would mean recreating both
  clusters at roughly three times the nodes. The second region is the redundancy; the trade-off is recorded in the decision log (D2 and
  `architecture.md`).
- **No tested restore drill** other than the failover test: state restores, the bootstrap import and the recreate-a-cluster path are
  documented but not exercised.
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
| Secrets in Secret Manager | **Implemented: demo workload and App A** | Layer `07-security-demo`: a pod in each cluster read `demo-api-key` (HTTP 200) and was refused `demo-forbidden` (HTTP 403), because `secretAccessor` is granted on one secret only. **App A (v3) reads `app-a-api-token` at startup in both clusters** through Workload Identity: no key file, the value is never in Terraform state (the version is added with gcloud), `app-a-runtime` is the only identity with access, and a failed read is logged and ignored so Secret Manager is not a startup dependency. `/config-check` returns status only. The value is held in memory and **nothing uses it**, and App B does not use Secret Manager. Secrets use automatic (multi-region) replication. See decisions D4 and D18. |
| Private cluster and Cloud NAT | **Not implemented** | Terraform switch exists (`enable_nat`); nodes are public and would not use NAT. Private nodes mean recreating both clusters (decision D15). |
| Network logging | **Implemented** | VPC flow logs on all three subnets (5-minute aggregation, 50% sampling) and logging on all three firewall rules, exported to BigQuery `network_logs`. A central log bucket `sre-central-logs` keeps audit logs and WARNING+ entries for 30 days. Project-level only; an organization-level aggregated sink was not set up. See D15. |
| Private Service Access | **Not configured, deliberately** | Needed only for Cloud SQL, Memorystore or AlloyDB, which are not used. Private Google Access is enabled on all subnets and is what lets nodes without external IPs reach Google APIs. See [architecture.md](architecture.md). |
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
