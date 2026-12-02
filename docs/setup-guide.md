# Setup guide

Step-by-step instructions to build the environment from an empty GCP project. Commands are PowerShell on Windows.
A full build takes about 45-60 minutes, mostly waiting for GKE and the load balancer. Expect about $5-6 per day
(see [cost-and-teardown.md](cost-and-teardown.md)).

> This guide was written from what was actually run, but the complete sequence has **not** been re-run from a clean
> project. `scripts/apply-all.ps1` is syntax-checked and mirrors the commands used; treat it as untested.
> The teardown script has also **not** been validated end to end against a fresh deployment. Manual Grafana, secret
> version, and domain/DNS steps, together with limited time, meant the full setup-and-teardown lifecycle was not rehearsed.

## 1. Prerequisites

| Tool | Used for |
|---|---|
| Google Cloud CLI (`gcloud`, `bq`) and the `gke-gcloud-auth-plugin` component | Auth, BigQuery, `kubectl` access to GKE |
| Terraform 1.5 or newer | All infrastructure |
| Docker Desktop (running) | Building the app images |
| `kubectl` | Cluster checks |
| Python 3 (optional) | Running `observability/load-test/loadgen.py` locally |

Accounts and access:

- A GCP billing account (the free trial is enough) and permission to create a project.
- A free Grafana Cloud stack.
- Permission to create service account keys in the project. If an organization policy blocks it
  (`iam.disableServiceAccountKeyCreation`), see step 7.

## 2. Project, billing and login

```powershell
$PROJECT_ID = "<your-project-id>"
gcloud projects create $PROJECT_ID --name="SRE Assessment"
gcloud billing projects link $PROJECT_ID --billing-account=<BILLING_ACCOUNT_ID>
gcloud config set project $PROJECT_ID
gcloud auth login
gcloud auth application-default login
gcloud auth application-default set-quota-project $PROJECT_ID
gcloud components install gke-gcloud-auth-plugin
```

Create a budget with alerts (Console, Billing, Budgets and alerts). Check quotas: this build needs about 4 vCPUs.

**Important:** if the environment variable `GOOGLE_APPLICATION_CREDENTIALS` is set to an old service account key,
Terraform and the scripts use that identity instead of your login. Clear it for the session:

```powershell
Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue
```

### Optional: put the project in a folder

Only if you have an organization. The folder is created by `00-bootstrap` when `TF_VAR_organization_id` is set (without it, no folder is created and nothing else changes).
Creating folders needs `roles/resourcemanager.folderCreator` on the organization, which **Organization Admin does not include**; grant it temporarily and remove it after.

```powershell
$env:TF_VAR_organization_id = "<numeric-org-id>"
gcloud organizations add-iam-policy-binding $env:TF_VAR_organization_id --member="user:<you>" --role=roles/resourcemanager.folderCreator
# apply 00-bootstrap (section 4), then:
terraform output folder_id
..\scripts\move-project-to-folder.ps1 -ProjectId $PROJECT_ID -FolderId <folder_id>
gcloud organizations remove-iam-policy-binding $env:TF_VAR_organization_id --member="user:<you>" --role=roles/resourcemanager.folderCreator
```

`gcloud projects move` does not exist in current gcloud, hence the script (it calls the Resource Manager API, and does nothing if the project is already in the folder).

## 3. Configure Terraform

```powershell
cd terraform
Copy-Item terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`: set `project_id`, and set `authorized_ip_cidr` to your public IP (`curl.exe -s https://api.ipify.org`)
followed by `/32`. The file is gitignored. If your IP changes, update it and re-apply `02-clusters`, or `kubectl` will stop working.

## 4. Apply the layers in order

Either run `scripts/apply-all.ps1 -ProjectId $PROJECT_ID -AlertEmail <address>` (asks before each apply), or run each layer by hand.
Quote `-var-file` arguments in PowerShell: `'-var-file=../terraform.tfvars'`.

| Layer | Command (from `terraform/<layer>`) | Takes | Check |
|---|---|---|---|
| `00-bootstrap` | `terraform init; terraform apply '-var-file=../terraform.tfvars'` | 1 min | Bucket `<project>-tfstate` exists (and the `SRE-Assessment` folder, if `TF_VAR_organization_id` is set) |
| `01-foundation` | `terraform init -backend-config="bucket=<project>-tfstate" -backend-config="prefix=01-foundation"; terraform apply '-var-file=../terraform.tfvars'` | 3-5 min | 63 resources: VPC, firewall, registry, IAM, 4 datasets, 4 BigQuery sinks, central log bucket and sink |
| `02-clusters` | same, `prefix=02-clusters` | 10-12 min | `gcloud container clusters list` shows two RUNNING clusters |

If `01-foundation` fails once with "Service account service-...@gcp-sa-logging does not exist", wait a minute and
apply again (see [troubleshooting.md](troubleshooting.md), issue 6).

Then get cluster credentials and name the contexts:

```powershell
gcloud container clusters get-credentials gke-primary --location us-central1-a --project $PROJECT_ID
gcloud container clusters get-credentials gke-secondary --location us-east1-b --project $PROJECT_ID
kubectl config rename-context "gke_${PROJECT_ID}_us-central1-a_gke-primary" primary
kubectl config rename-context "gke_${PROJECT_ID}_us-east1-b_gke-secondary" secondary
kubectl --context primary get nodes
kubectl --context secondary get nodes
```

## 5. Build and push the images

```powershell
.\scripts\build-push.ps1 -ProjectId $PROJECT_ID   # default tag v3, matching 03-workloads
```

Both `app-a:v3` and `app-b:v3` must exist in Artifact Registry before the workloads layer, or the pods will sit in
`ImagePullBackOff`.

## 6. Workloads and load balancer

| Layer | Prefix | Takes | Check |
|---|---|---|---|
| `03-workloads` | `03-workloads` | 2-3 min | `kubectl --context primary get pods -n app-a` shows 2/2 Running, same for `app-b` and the secondary |
| `04-lb` | `04-lb` | 1-2 min to apply, **3-5 min to start serving** | `terraform output lb_ip`; then `curl http://<lb_ip>/a/` returns JSON |

The load balancer returns connection errors, then 404, then 200 for a few minutes after it is created. That is normal.
Check the backends:

```powershell
gcloud compute backend-services get-health app-a-backend --global --project $PROJECT_ID
```

Every endpoint should be `HEALTHY` (there are 2 pods per cluster).

## 7. Grafana dashboard

See [grafana.md](grafana.md). In short: create a Grafana service account token (`~/.grafana/token.txt`), install the
BigQuery plugin through the API, create the `grafana-reader` key (`~/.grafana/grafana-reader-key.json`), then apply
`05-observability`. Then apply `06-alerts` (alerts; set `TF_VAR_alert_email` or pass `-var alert_email=<address>`) and `07-security-demo` (Secret Manager and Workload Identity demo, and App A's secret `app-a-api-token`). **Add the secret value afterwards** (the Terraform deliberately holds none) with the `app_a_token_add_version_command` output, then restart App A so it reads it: `kubectl --context primary -n app-a rollout restart deploy/app-a` and the same for `secondary`. Until then `/config-check` shows `loaded: false` and the app runs normally. `08-dns` follows `04-lb`; it **imports** the DNS zone that the Cloud Domains registration wizard creates, so register your domain first (console: Network Services, Cloud Domains, choose the default name servers) or remove the `import` block in `terraform/08-dns/main.tf` and let Terraform create the zone, then point the domain at it. The HTTPS certificate in `04-lb` stays in `PROVISIONING` until the domain resolves to the load balancer IP. Never run this path from scratch: it is documented, not tested.

If key creation is blocked by an organization policy and you hold `roles/orgpolicy.policyAdmin`, override it for this
project only (and restore it at teardown):

```powershell
gcloud resource-manager org-policies disable-enforce iam.disableServiceAccountKeyCreation --project $PROJECT_ID
```

## 8. Generate traffic

BigQuery and the dashboard are empty until requests are made, and logs take a few minutes to arrive.

```powershell
python observability\load-test\loadgen.py --base-url http://<lb_ip> --duration 240 --workers 4
# To measure a rollout, run observability\load-test\rollout-probe.yaml inside the cluster being rolled (see the comments in that file).
# 4 workers send about 500 requests a minute. Cloud Armor limits one IP to 600 a minute (429s above that), so do not add workers.
```

To send traffic from inside a cluster (the load balancer then picks that cluster), see the header of
`observability/load-test/loadgen-job.yaml`.

## 9. Verify and see the results

```powershell
.\scripts\verify.ps1 -ProjectId $PROJECT_ID -GrafanaUrl https://<stack>.grafana.net
.\scripts\run-queries.ps1 -ProjectId $PROJECT_ID
.\scripts\failover-test.ps1 -LbIp <lb_ip>
```

`verify.ps1` prints PASS or FAIL for the clusters, replicas, endpoint, log export and dashboard panels.
`run-queries.ps1` saves all BigQuery sample query results. `failover-test.ps1` takes the primary cluster's apps
offline for about 3 minutes, so only run it when that is acceptable.

## 10. Tear down

```powershell
.\scripts\teardown.ps1 -ProjectId $PROJECT_ID
```

**Validation caveat:** `teardown.ps1` is documented but has not been run end to end against a fresh deployment. The
setup requires manual Grafana credentials/plugin configuration, adding the Secret Manager version, and domain/DNS
configuration; limited time prevented rehearsing the entire lifecycle. Do not assume a successful teardown from the
script alone. Follow the post-teardown checklist in [cost-and-teardown.md](cost-and-teardown.md), check for remaining
resources and charges, and use project deletion only after confirming the project ID and that nothing in it must be kept.

Then follow the checklist in [cost-and-teardown.md](cost-and-teardown.md).

## Troubleshooting pointers

| Symptom | Likely cause | Fix |
|---|---|---|
| Terraform 403 on creating a resource, naming an unrelated service account | `GOOGLE_APPLICATION_CREDENTIALS` points to an old key | Clear the variable |
| "Too many command line arguments" with `-var-file` | PowerShell splits the unquoted argument at the dot | Quote it |
| `ImagePullBackOff` | Images not pushed, or nodes lack Artifact Registry read access | Run `build-push.ps1`; check the `gke-nodes` service account |
| `curl` to the LB IP fails or returns 404 | Load balancer still programming | Wait 3-5 minutes; check backend health |
| Backends `UNHEALTHY` | Health-check firewall rule or `/healthz` failing | Check the `sre-allow-lb-health-checks` rule allows tcp:8080 from `130.211.0.0/22` and `35.191.0.0/16` |
| No rows in BigQuery | Sink or writer permission missing, or no traffic yet | Check `gke_system_logs.export_errors`; generate traffic; wait a few minutes |
| `bq ls <dataset>` crashes | Bug in `bq` 2.1.28 on Windows | Use `bq query` against `INFORMATION_SCHEMA` |
| Terraform "Error acquiring the state lock" | A previous run was interrupted | Confirm nothing is running, then `terraform force-unlock <numeric ID from the error>` |
| Grafana data source cannot be created | BigQuery plugin not installed, or key file missing | See [grafana.md](grafana.md) |
