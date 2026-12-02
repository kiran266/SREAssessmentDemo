# Architecture

Two GKE Standard clusters in different regions run two stateless web applications. One global external load balancer
sends customers to the nearest healthy cluster and fails over if one goes down. Logs flow to BigQuery and metrics to
Cloud Monitoring, and a Grafana Cloud dashboard reads both. Everything is created with Terraform.

## Diagram

```mermaid
flowchart TB
    user([Customer]) -->|HTTP :80| ip["Global static IP<br/>136.82.131.17"]
    ip --> lb["Global external Application LB<br/>forwarding rule, HTTP proxy, URL map<br/>/ and /a/ to app-a, /b/ to app-b"]

    lb -->|"app-a-backend<br/>health check /healthz"| nega1["NEG app-a-neg<br/>us-central1-a"]
    lb --> nega2["NEG app-a-neg<br/>us-east1-b"]
    lb -->|"app-b-backend"| negb1["NEG app-b-neg<br/>us-central1-a"]
    lb --> negb2["NEG app-b-neg<br/>us-east1-b"]

    subgraph primary["gke-primary (us-central1-a), gke-primary-subnet 10.10.0.0/20"]
        pa1["app-a x2 pods<br/>HPA 2-4, PDB"]
        pb1["app-b x2 pods<br/>HPA 2-4, PDB"]
    end
    subgraph secondary["gke-secondary (us-east1-b), gke-secondary-subnet 10.11.0.0/20"]
        pa2["app-a x2 pods<br/>HPA 2-4, PDB"]
        pb2["app-b x2 pods<br/>HPA 2-4, PDB"]
    end
    nega1 --> pa1
    negb1 --> pb1
    nega2 --> pa2
    negb2 --> pb2
    pa1 -.->|"/call-b"| pb1
    pa2 -.->|"/call-b"| pb2

    primary -->|stdout JSON logs| cl[Cloud Logging]
    secondary -->|stdout JSON logs| cl
    lb -->|request logs| cl
    cl -->|"4 log sinks"| bq[("BigQuery<br/>app_logs, gke_system_logs, lb_logs, network_logs")]
    primary -->|metrics| cm[Cloud Monitoring]
    secondary -->|metrics| cm
    bq --> graf["Grafana Cloud dashboard<br/>(read-only service account)"]
    cm --> graf
    cl -.->|tracebacks| er[Error Reporting]

    ar[(Artifact Registry<br/>apps/app-a, app-b)] -.->|image pull| primary
    ar -.-> secondary
```

Everything lives in one VPC (`sre-vpc`) with subnets `gke-primary-subnet`, `gke-secondary-subnet` and `ops-subnet`.

## Customer traffic flow

The six steps from the problem statement, against what is actually deployed.

| Step | In the problem statement | What actually happens here |
|---|---|---|
| 1. DNS | Cloud DNS maps the domain to the load balancer IP | **Implemented**: `sreassessment-demo.com` is registered in Cloud Domains and its public Cloud DNS zone (Terraform layer `08-dns`) has A records for the apex and `www` pointing at the load balancer's static IP, `136.82.131.17`. |
| 2. Global load balancer | SSL termination, URI routing, Cloud Armor, geo routing | The global external Application LB routes by URI (`/` and `/a/` to app-a, `/b/` to app-b, prefix stripped) and picks the nearest healthy backend. TLS is terminated here with a Google-managed certificate (minimum TLS 1.2). A Cloud Armor policy is attached to both backend services and **enforces**: SQL injection and XSS payloads get 403, and more than 600 requests a minute from one IP get 429. |
| 3. Routing to GKE | Cluster-specific NEGs, failover | Each Service has a `cloud.google.com/neg` annotation, so GKE creates a standalone NEG per cluster and the load balancer uses all four as backends. Failover is by health check (3 failed probes, 10 s apart). |
| 4. Ingress controller | GKE Ingress or NGINX | **No separate ingress controller.** The load balancer sends traffic straight to pod IPs through the NEGs (container-native load balancing), so there is no extra hop. |
| 5. Service to pods | ClusterIP or NodePort behind NEG, rolling updates | `ClusterIP` Service behind a NEG, 2 replicas per app per cluster, rolling update with `maxUnavailable: 0`, PodDisruptionBudget of 1. |
| 6. Response | Latency, logs and traces collected | The same path in reverse. Request logs go to `lb_logs`, app logs to `app_logs`, metrics to Cloud Monitoring. Distributed traces go to Cloud Trace from both clusters (OpenTelemetry in both apps; 25% sampling). Spans carry `k8s.cluster.name`, `k8s.pod.name`, `service.name` and `service.version` (v3). |

## Design decisions

| Decision | Why | Trade-off |
|---|---|---|
| GKE Standard, zonal clusters, 1 `e2-medium` node each (autoscaling 1-2) | Cheapest option that still shows node pools. Fits the trial quotas. | A node or zone failure takes that cluster down; the other cluster covers it. |
| Two clusters in different regions behind one global load balancer | Gives regional redundancy, nearest-cluster routing and failover, which the problem statement asks for. | More cost and more Terraform than one cluster. |
| Standalone NEGs and a Terraform-built load balancer, not Multi-cluster Ingress | MCI is a product built for this, but it needs fleet setup and adds time. Standalone NEGs behind one backend service give the same routing and failover. | Not the product the problem statement names. Each Service must be annotated, and NEG names are fixed so Terraform can look them up. |
| Plain HTTP between the load balancer and the pods | TLS ends at the load balancer, which is the usual setup and keeps the apps simple. | Traffic inside Google's network is not encrypted. A service mesh would add mTLS but costs more. |
| Public nodes, API restricted to one IP (`authorized_ip_cidr`) | Avoids Cloud NAT cost and time. | Nodes have external IPs (inbound is still blocked by firewall rules). Private nodes and Cloud NAT are a Terraform switch (`enable_nat`), not deployed. |
| Four log datasets, one per BigQuery sink (plus one central log bucket) | One bad source cannot block another (see the incident in [troubleshooting.md](troubleshooting.md)). Schemas stay separate. | More datasets to manage. |
| Kubernetes metrics from Cloud Monitoring, logs from BigQuery | Metrics are not log exports, so Cloud Monitoring is the right source for restarts, CPU and memory. | Two data sources in Grafana. |
| Layered Terraform with remote state in GCS | Each layer applies and destroys on its own. The Kubernetes and Grafana providers need the clusters and Grafana to exist first. | Layers must be applied in order. |
| Apps log one JSON line per request | One schema across both apps, queryable in BigQuery with no parsing. | Health probes are not logged, by design. |

## What the brief asked for, what was built, and why

Only items where the build differs from the wording of the brief, or where a position is needed, are listed. Everything else is in the
README status table.

| Brief says | Built | Why | Consequence |
|---|---|---|---|
| Multi-cluster Ingress (MCI) or Multi-cluster Services (MCS) | Terraform-built global external Application LB with a **standalone NEG per cluster** as backends | MCI needs fleet registration, a config cluster and extra APIs, and it is paid per fleet pod. Standalone NEGs give the same single global IP, nearest-healthy-cluster routing and health-check failover. | The brief's named product is not used. The failover was tested (13 s). Each Service carries a NEG annotation and NEG names are fixed in Terraform. |
| GKE Ingress or NGINX controller (step 4) | **None.** The LB sends traffic directly to pod IPs (container-native load balancing). | One hop fewer, and no ingress controller to run, patch or pay for. | No in-cluster ingress features (per-cluster path rules, rate limits). Those are done at the LB and Cloud Armor instead. |
| Zonal or regional GKE | **Zonal** Standard clusters, one per region | A regional cluster triples the node count per cluster (one per zone), which does not fit the trial quota or the budget. | A zone outage takes that cluster down. The second region is the redundancy, and was tested by failover. |
| Zero-downtime rolling updates | `maxUnavailable: 0`, `maxSurge: 1`, PodDisruptionBudget, readiness probes, a startupProbe (v3), LB connection draining 300 s, 10 s `preStop` drain | These are the standard controls. | v1 to v2 was **measured as not zero-downtime** (0.08% and 0.27% of probe requests failed). v2 to v3, the first release with the drain on the old pods, failed 0 of 2,697 and 0 of 2,718. One rollout per cluster, so this is evidence and not a guarantee. See [security-ha-dr.md](security-ha-dr.md), D12 and D18. |
| Anthos Service Mesh, mTLS, canary traffic shaping | Not deployed. Canaries are done per cluster by tagging one cluster's image first (`image_tag_secondary`). | Mesh adds control-plane cost and capacity that two `e2-medium` nodes cannot spare. | Traffic between LB and pods is plain HTTP inside Google's network. No mesh tracing hooks; app-level OpenTelemetry is used instead. |
| Shared VPC | Single VPC in the one project | There is no host project or separate networking team. | None for this build. |
| Private Service Access (PSA) | **Not configured, deliberately.** Private Google Access is on for all three subnets. | PSA is a VPC peering to a Google-managed network. It is needed only for managed services that live there, such as Cloud SQL, Memorystore and AlloyDB. None are used (both apps are stateless). Reaching Google APIs (BigQuery, Secret Manager, Artifact Registry, Pub/Sub) from nodes without external IPs is Private Google Access, which is already enabled, so the brief's "Private Service Access for Google APIs" is met by that feature. | If App B later adds Cloud SQL or Redis, reserve a range, create the service networking connection, and set its deletion policy so teardown does not hang on the peering. |
| Cloud NAT for outbound egress | Not deployed; nodes have public IPs and inbound is blocked by firewall rules | Avoids NAT cost and gateway time. A Terraform switch exists (`enable_nat`). | Nodes can reach the internet directly. Private nodes were not tested. **NAT was explicitly skipped in Phase 2** (decision D15): nodes have public IPs and would not use it, and making them private means recreating both clusters. |
| Pub/Sub, Cloud SQL or Memorystore for App B | Not used; App B is stateless | The brief says "can use". Nothing in the assessment needs state. | See "State, backups and recovery" in [security-ha-dr.md](security-ha-dr.md). |
| Resource hierarchy (Folder, Project) | Organization, then the `SRE-Assessment` folder, then the project | The brief asks for it, and the account was allowed to do it. The folder is in Terraform (`00-bootstrap`, with `prevent_destroy`); the project is moved in once with a script, because importing the project into Terraform would let Terraform plan to delete it. | The folder adds no function by itself. IAM is still bound on the project, not the folder, and there are no folder-level policies. Evidence 24, decision D17. |
## Requirement coverage

See the status table in the [README](../README.md#status-against-the-problem-statement) for every item in the
problem statement, marked implemented and verified, documented only, or not done.
