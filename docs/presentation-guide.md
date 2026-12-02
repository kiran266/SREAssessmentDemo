# Presentation guide (60 minutes, mixed audience)

For you, not for the assessors. Every number here comes from the real evidence in `docs/evidence/`.

## The story in one breath

"I built two GKE clusters in two regions behind one global load balancer, deployed two stateless apps to both, sent
their logs to BigQuery and metrics to Cloud Monitoring, put it all on a Grafana dashboard, wrote it all in Terraform, and
proved that when one cluster fails, traffic moves to the other in about 13 seconds."

## Cheat sheet: numbers to know

| Fact | Value |
|---|---|
| Project | `sre-assessment-516401-d6`, under an organization |
| Clusters | `gke-primary` (us-central1-a), `gke-secondary` (us-east1-b), GKE Standard zonal, Kubernetes 1.36 |
| Nodes | 1 `e2-medium` per cluster, autoscaling 1 to 2 |
| Pods | 2 replicas per app per cluster = 8 pods; HPA 2 to 4 at 70% CPU |
| Public endpoint | `https://www.sreassessment-demo.com` or `http://136.82.131.17` (`/` and `/a/` = app-a, `/b/` = app-b) |
| Terraform | 6 layers, about 100 resources: 1 bootstrap, 46 foundation, 4 clusters, 38 workloads, 7 load balancer, 4 Grafana |
| Log datasets | `app_logs`, `gke_system_logs`, `lb_logs`, one sink each, 14-day table expiry |
| BigQuery data | about 21,000 app log rows and 18,000 load balancer rows by the end |
| Sample queries | 9 files, all run against real data |
| Dashboards | Four: Platform Overview (7 panels; 3 BigQuery, 4 Cloud Monitoring, the last for Cloud Armor denies), Cluster health and scaling (9), Network and edge (7), Audit and control plane (5). 28 panels in all, with cluster filters on the first three. |
| Load test | about 2,000 requests from my PC (served by primary) and about 1,900 from inside the secondary (served by secondary), plus later runs |
| Intentional errors | `/error` returns 500, `/items/99` returns 404, `/slow` sleeps 200 to 2,000 ms |
| Error rate seen | roughly 3% to 9% per minute (all intentional) |
| Latency seen | p50 about 2 ms in the app and about 25 ms at the load balancer; p95 about 0.7 to 1.3 s; p99 about 1.7 to 1.9 s (from `/slow`) |
| HPA | scaled app-a in the secondary from 2 to 3 pods and back under `/cpu` load |
| Failover | first response from the survivor after **13 s**; about 13 of 573 requests (2.3%) returned 503 in that minute, none after; primary pods ready in 31 s, served again 15 s later |
| Health check | every 10 s, 3 failures = unhealthy |
| Issues logged | 16, all real; featured incident is the log export dropping entries |
| Cost | about $5 to $6 per day (estimate, not checked against billing) |

## Run of show (60 minutes)

| Time | Section | What to show | Say |
|---|---|---|---|
| 0:00 to 0:03 | Context | README | The brief, the four graded items, and that you will be honest about what is and is not done. |
| 0:03 to 0:11 | Architecture | The Mermaid diagram in `docs/architecture.md` | Follow one request from the IP to a pod and back. Then explain the three or four decisions that matter most (below). |
| 0:11 to 0:16 | Infrastructure as code | `terraform/` folder, the layer table | Six layers, each applied and destroyed on its own because later layers need earlier ones (the Kubernetes and Grafana providers need the clusters and Grafana to exist). Remote state in a versioned GCS bucket. |
| 0:16 to 0:24 | Live: the endpoint | Terminal | `curl` the IP several times and show `cluster` and `pod` change. Show `kubectl get pods` in both clusters. Show the HPA. |
| 0:24 to 0:34 | Live: log analysis | BigQuery console | Run query 01 (error rate) and 03a (percentiles). Explain that the error rate needs a denominator. Show the per-cluster query (06). |
| 0:34 to 0:40 | Live: Grafana | The dashboard | Walk the 7 Platform Overview panels, then show the HPA events table on Cluster health (it shows the live load-test scale-up and scale-down) and the firewall panels on Network and edge. Say which are BigQuery and why the Kubernetes ones are Cloud Monitoring. Restart traffic before this. |
| 0:40 to 0:45 | Failover | `08-failover-test.txt` (or run it) | 13 seconds, about 2% of requests failed, how you measured it, and the correction you made to your own script. |
| 0:45 to 0:50 | Incident | `troubleshooting.md`, featured incident | Symptom, detection, root cause, fix, prevention, and the Error Reporting lesson. |
| 0:50 to 0:55 | Gaps and next steps | README "Not done" rows | State them before anyone asks. |
| 0:55 to 1:00 | Q&A buffer | | |

If time is short, cut the Terraform walkthrough to two minutes and skip the Grafana panel-by-panel tour.

## Before you present

1. Restart traffic so the dashboard is not empty. The default window is the last 3 hours.
2. Run `.\scripts\verify.ps1` once to confirm everything is still up.
3. Have these open: README, `architecture.md`, the BigQuery console, Grafana, one terminal with `$LB = "136.82.131.17"`.
4. Have the screenshot ready as a backup in case the live dashboard misbehaves.
5. Do **not** run the failover test live unless you want to; describe it and show the evidence file.

## The decisions that matter, in one line each

1. **Two regions, one global load balancer.** Regional redundancy plus nearest-cluster routing and automatic failover.
2. **Standalone NEGs instead of Multi-cluster Ingress.** Same routing and failover, less setup. The honest trade-off is that it is not the product the brief names.
3. **GKE Standard, zonal, one small node each.** Cheapest option that still shows node pools. A zone failure takes that cluster down, and the other covers it.
4. **HTTPS terminates at the load balancer.** The traffic from the load balancer to the pods is plain HTTP inside Google's network.
5. **Public nodes with the API locked to one IP.** Avoids NAT cost and time. Private nodes are a Terraform switch, not deployed.
6. **Four log datasets.** One bad source cannot block the others. This is what limited the damage in the incident.
7. **Metrics from Cloud Monitoring, logs from BigQuery.** Right tool per data type.
8. **Layered Terraform.** Each layer has its own state and can be destroyed separately.

## The incident, as a story (5 minutes)

1. **What I noticed.** While checking that logs reached BigQuery, a table called `export_errors` had appeared in the GKE system dataset.
2. **What it meant.** 68 entries from one system container (`install-cni`) were rejected with `invalid_schema`.
3. **How I found out why.** Two SQL queries on that table: first which sink and error, then which container.
4. **Root cause.** Every container writes to one shared `stdout` table. My sink filter included kube-system containers, and that container's JSON did not match the schema BigQuery had already inferred.
5. **Fix.** Removed that clause from the sink filter in Terraform and applied it.
6. **What limited the damage.** App logs go to a separate dataset, so they were never affected.
7. **What I would change.** Nothing alerted me. Error Reporting had already flagged it as "Cloud Logging sink configuration error". I would alert on the log export error count.
8. **An honest caveat.** The last error was before my fix, and that container only logs at node start, so "no new errors" is encouraging but not proof.

## What to say about the gaps (say it first)

"Here is what I did not do, and why." Then read the "Not done" rows: Cloud Profiler runs but I have not viewed a profile, public nodes, App A reads a secret but nothing uses it (App B uses none), the zero-downtime result is one rollout per cluster, and the
full Terraform has not been re-run from a clean project. This builds trust; do not wait to be asked.

## Likely questions and answers

**Architecture**

1. *Walk me through what happens when a customer opens the URL.* The static IP belongs to a global forwarding rule. The
   HTTP proxy and URL map pick the backend service by path. The backend service sends the request to the nearest healthy
   network endpoint group, which points straight at pod IPs. The app answers and logs a JSON line. The response returns on
   the same path.
2. *Why two clusters?* Regional redundancy, nearest-cluster routing and failover, which the brief asks for.
3. *Why not Multi-cluster Ingress?* It is built for this, but needs fleet setup and extra time. Standalone NEGs behind one
   backend service give the same routing and failover. It is a trade-off I chose and would revisit.
4. *Why a NEG instead of an ingress controller?* The load balancer sends traffic directly to pods, which removes a hop and
   lets health checks run against each pod.
5. *How does the load balancer know a cluster is down?* The health check hits `/healthz` on every pod every 10 seconds;
   three failures mark it unhealthy and traffic stops going there.
6. *What is the single point of failure?* A single node per cluster means a zone problem takes that cluster out, and the
   other cluster covers it. The global load balancer itself is a managed service.

**Operations**

7. *How did you test failover and what did you find?* I scaled both apps in the primary to zero while probing every second.
   The secondary answered after 13 seconds. The load balancer logs show about 13 of 573 requests in that minute returned
   503, none after. The primary served again about 15 seconds after its pods were ready.
8. *Could failover be faster?* Yes, by shortening the health check interval and failure threshold, at the risk of
   flapping.
9. *Did anything surprise you in the failover?* After scaling to zero and back, the NEG kept two stale unhealthy endpoints.
   The controller will not sync when the endpoint count hits zero. There was no customer impact, and I documented it.
10. *Your script said zero errors but you say 13. Which is right?* The script only counted failures after the first
    good response. The load balancer logs cover all traffic, so 13 is right. I fixed the script and corrected the
    evidence file.
11. *How does autoscaling work here?* An HPA targets 70% CPU with 2 to 4 replicas. Under the `/cpu` load it scaled app-a in
    the secondary from 2 to 3 pods and back. Each node is small, so a further scale-up would add a second node.
12. *How do you deploy updates without downtime?* Rolling updates with no pods unavailable, readiness probes, and a
    PodDisruptionBudget. I configured this but did not test a rollout.

**Observability**

13. *Why is error rate hard in BigQuery?* A rate needs a denominator. I compute 5xx divided by all requests per minute.
14. *Why are some panels not BigQuery?* Pod restarts, CPU and memory are metrics, not logs, so they come from Cloud
    Monitoring. Only logs are exported to BigQuery.
15. *What do your latency numbers mean?* About 2 ms median inside the app and about 25 ms at the load balancer, because
    the load balancer includes network time. The high p95 and p99 come from the deliberate `/slow` endpoint.
16. *Is the 5% error rate a problem?* No. The traffic includes intentional failures (`/error` and `/items/99`), and the
    queries show the failures are exactly those paths.
17. *How would you alert on this?* Alert on the 5xx rate, restart count and the log export error count. I created exactly
    those three alert policies (layer `06-alerts`) with an email channel. The 5xx threshold is 2%, which also fires during
    load tests because the demo apps fail on purpose (decision D3).
18. *How do your logs get to BigQuery?* Three Cloud Logging sinks with their own writer identities that have write access to
    only their own dataset. Tables are partitioned and expire after 14 days.

**Security**

19. *How is access controlled?* Nodes run as a least-privilege service account, containers run non-root with a read-only
    filesystem, the Kubernetes API is limited to one IP, and ingress is denied by default.
20. *Is Workload Identity working?* Yes, for a demo workload. A Job in each cluster authenticated as `secrets-demo` with no key file, read one
    secret (HTTP 200) and was refused another (403). The main apps are configured the same way but never call Google APIs.
    Secrets are global, so the secondary can read them during a failover (decision D4).
21. *What about the Grafana key?* Grafana Cloud is outside GCP, so it needs a key for a read-only service account. It is
    outside the repo and in a private state bucket, and I delete it at teardown. The organization blocked key creation, so
    I overrode that policy for this project only.
22. *Is it HTTPS?* Yes. I registered a domain, a Google-managed certificate covers the apex and `www`, and TLS ends at the global load balancer with a minimum of TLS 1.2. The certificate took about 8 minutes to become active and 1.5 more minutes before the edge served it; the redirect took about 3 minutes to take effect. HTTP requests for the domain names get a 301 redirect, while the raw IP is still served over HTTP because the certificate does not cover an IP address. Cloud Armor is attached and enforcing: I ran it in preview first, saw zero false positives on 1,503 realistic requests, then enforced. SQL injection and XSS get 403 and bursts above 600 requests a minute from one IP get 429.

**Terraform and process**

23. *Can I rebuild this from scratch?* Each layer was applied and verified, and `apply-all.ps1` mirrors the steps. I have
    not re-run the whole sequence from a clean project, and I say so.
24. *What went wrong?* Forty-one logged issues. The main ones: a stray credentials variable made Terraform run as the wrong
    identity, a log sink filter dropped entries, a race on the sink's writer identity, and state locks.
25. *What would you do with another day?* Add cluster labels to trace spans, give the nodes headroom and shift traffic away before rollouts, private nodes, and a clean
    rebuild test.
26. *What does it cost?* About $5 to $6 per day by my original estimate, mostly the two clusters, plus about $0.35 a day for Cloud Armor and a few cents an hour for each extra node the autoscaler added (both clusters now have two). Those are estimates; I have not compared them with the billing console.

27. *Did you roll out tracing with zero downtime?* No, and I measured it instead of claiming it. A probe pod inside each cluster sent about 4 requests a second through the load balancer during the rollout. The service stayed up, but 2 of 2,454 requests failed on the secondary (0.08%) and 7 of 2,568 on the primary (0.27%): five stalls and two 503s. The 503s came within a second of an old pod being killed, because the old pods had no `preStop` drain hook, so the load balancer briefly kept sending them traffic. The new pods have the hook, which should make the next rollout cleaner; that is not yet tested.
28. *What else did the rollout teach you?* The nodes were at 88% CPU requests, so surge pods could not schedule, the autoscaler added a node, and system pods preempted two of our pods. Tracing also doubles the start time (about 8 s against 3 to 4 s), and the spans lack a cluster label. These are listed as open items in the decision log (D12).

## Phrases that help

- "I chose X over Y because Z. The trade-off is W."
- "I did not verify that, so I cannot claim it."
- "That is a gap, and here is how I would close it."
- "Here is the evidence" (then open the file).

## Things to avoid

- Do not say it is production-ready.
- Do not say the Terraform was tested from scratch.
- Do not quote the cost as exact.
- Do not say the secret is "used": App A reads it at startup and reports only its length. Do not say a Profiler profile was viewed (only API calls were confirmed). Do not say rollouts are zero-downtime: the last two dropped nothing, one rollout per cluster, and the one before them dropped about 0.1 to 0.3%.
- If you do not know, say "I do not know, but I would check X".
