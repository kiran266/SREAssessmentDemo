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
    cl -->|"3 log sinks"| bq[("BigQuery<br/>app_logs, gke_system_logs, lb_logs")]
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
| 6. Response | Latency, logs and traces collected | The same path in reverse. Request logs go to `lb_logs`, app logs to `app_logs`, metrics to Cloud Monitoring. Distributed traces go to Cloud Trace from the **secondary cluster only** for now (the apps are instrumented; the primary still runs the untraced v1 images). |

## Design decisions

| Decision | Why | Trade-off |
|---|---|---|
| GKE Standard, zonal clusters, 1 `e2-medium` node each (autoscaling 1-2) | Cheapest option that still shows node pools. Fits the trial quotas. | A node or zone failure takes that cluster down; the other cluster covers it. |
| Two clusters in different regions behind one global load balancer | Gives regional redundancy, nearest-cluster routing and failover, which the problem statement asks for. | More cost and more Terraform than one cluster. |
| Standalone NEGs and a Terraform-built load balancer, not Multi-cluster Ingress | MCI is a product built for this, but it needs fleet setup and adds time. Standalone NEGs behind one backend service give the same routing and failover. | Not the product the problem statement names. Each Service must be annotated, and NEG names are fixed so Terraform can look them up. |
| Plain HTTP between the load balancer and the pods | TLS ends at the load balancer, which is the usual setup and keeps the apps simple. | Traffic inside Google's network is not encrypted. A service mesh would add mTLS but costs more. |
| Public nodes, API restricted to one IP (`authorized_ip_cidr`) | Avoids Cloud NAT cost and time. | Nodes have external IPs (inbound is still blocked by firewall rules). Private nodes and Cloud NAT are a Terraform switch (`enable_nat`), not deployed. |
| Three log datasets, one per sink | One bad source cannot block another (see the incident in [troubleshooting.md](troubleshooting.md)). Schemas stay separate. | More datasets to manage. |
| Kubernetes metrics from Cloud Monitoring, logs from BigQuery | Metrics are not log exports, so Cloud Monitoring is the right source for restarts, CPU and memory. | Two data sources in Grafana. |
| Layered Terraform with remote state in GCS | Each layer applies and destroys on its own. The Kubernetes and Grafana providers need the clusters and Grafana to exist first. | Layers must be applied in order. |
| Apps log one JSON line per request | One schema across both apps, queryable in BigQuery with no parsing. | Health probes are not logged, by design. |

## Requirement coverage

See the status table in the [README](../README.md#status-against-the-problem-statement) for every item in the
problem statement, marked implemented and verified, documented only, or not done.
