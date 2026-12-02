# Cost and teardown

## Estimated cost while running

These are estimates from list prices I remembered, not looked up and not read from the billing console. Check
**Billing, Reports** for the real numbers.

| Item | Estimate |
|---|---|
| GKE management fee, 2 clusters | About $0.20/hr in total. One zonal cluster per billing account gets a monthly credit (about $74), so about half of this is covered. |
| 2 nodes, `e2-medium` | About $0.07/hr in total |
| Node disks, 2 x 30 GB | About $0.01/hr |
| Global load balancer forwarding rule and static IP | About $0.03/hr |
| Second secondary node (added by the autoscaler during a rollout) | A few cents an hour while it exists; it scales back down when idle |
| Cloud Armor policy with 4 rules and test traffic | About $0.35 a day (policy about $5 a month, each rule about $1 a month, $0.75 per million requests; estimate, not checked against billing) |
| Node external IPs | About $0.01/hr |
| Logging, BigQuery, Artifact Registry, state bucket, Grafana Cloud | Pennies per day at this volume (free tiers) |
| **Total** | **About $5-6 per day**, roughly $0.20-0.25 per hour |

The two clusters drive almost all of it. Stopping nodes does not stop the management fee; only deleting a cluster does.
Budgets (`sre-assessment-budget`, $50 with alerts at 25/50/90% and a forecast alert) only send emails and do not
stop spending.

## Teardown

Order matters: the load balancer and Kubernetes layers must go before the clusters and network.

> **Not validated end to end:** `scripts/teardown.ps1` has not been run against a complete fresh deployment. Manual
> setup steps (Grafana credentials/plugin configuration, adding the Secret Manager version, and domain/DNS setup) and
> limited time meant the full provision-and-cleanup lifecycle was not rehearsed. The instructions below describe the
> intended cleanup, not a proven one-command teardown. Check the post-teardown checklist and billing for leftovers.

```powershell
.\scripts\teardown.ps1 -ProjectId <PROJECT_ID>
```

It asks you to type the project ID, then destroys `07-security-demo`, `06-alerts`, `05-observability`, `04-lb`, `03-workloads`, `02-clusters` and
`01-foundation`, in that order. It is safe to re-run if a step fails. Four resources are protected with `prevent_destroy` and are
**kept**: the DNS zone, the load balancer's static IP (`sre-lb-ip`), the state bucket and the `SRE-Assessment` folder (both in `00-bootstrap`). The script removes the DNS records and the rest of
the load balancer, and leaves those three. To also release the static IP, add `-ReleaseProtected`. To remove the state bucket, edit
`terraform/00-bootstrap/main.tf` (remove `prevent_destroy`) and run `terraform destroy -var-file=../terraform.tfvars -var state_force_destroy=true` there.
An idle static IP is billed, so release it unless you need it. The folder costs nothing and can stay. To remove it, first move the project out (or delete the project), then remove `prevent_destroy` and `deletion_protection` in `00-bootstrap/main.tf` and destroy it there.

Things Terraform does **not** clean up:

1. `~/.grafana/grafana-reader-key.json`: delete it (the key itself is removed when the `grafana-reader` service account
   is destroyed, but the local file stays).
2. `~/.grafana/token.txt`: delete it and remove the `terraform` service account in Grafana.
3. The `loadgen` namespaces and jobs, which die with the clusters.
4. The org policy override for service account keys, if you made one. Restore it with:
   ```powershell
   gcloud resource-manager org-policies delete iam.disableServiceAccountKeyCreation --project <PROJECT_ID>
   ```
5. The project and billing link, if you want the project gone: `gcloud projects delete <PROJECT_ID>`.

## Post-teardown checklist

Run these; each should return nothing.

```powershell
gcloud container clusters list --project <PROJECT_ID>
gcloud compute forwarding-rules list --global --project <PROJECT_ID>
gcloud compute addresses list --global --project <PROJECT_ID>
gcloud compute instances list --project <PROJECT_ID>
gcloud compute disks list --project <PROJECT_ID>
gcloud artifacts repositories list --project <PROJECT_ID>
bq ls --project_id <PROJECT_ID>
```

Then open **Billing, Reports** the next day and confirm charges have stopped.

## Domain and DNS

- The domain `sreassessment-demo.com` is registered in Cloud Domains for about $12 a year (one-year commitment, auto-renew on). It is **not** removed by `teardown.ps1`. Cancel it in the console (Network Services, Cloud Domains) if you no longer want it; an early cancellation can carry a fee.
- The Cloud DNS zone costs about $0.20 a month and is protected with `prevent_destroy`, because a recreated zone can get different name servers. `teardown.ps1` removes only the two A records.
- I have not verified whether deleting the project also removes the registration.
