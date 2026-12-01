# Troubleshooting log

Running log of problems hit while building this project. The best real issue is written up
in full at the bottom (symptom, impact, detection, investigation, root cause, fix, prevention).
Only real issues are recorded here.

## Issues log

| # | Time (UTC) | Phase | Symptom | Root cause | Fix |
|---|---|---|---|---|---|
| 1 | 2026-12-01 | Setup | `gcloud components install` failed in non-interactive mode | gcloud wanted its bundled Python | Ran `gcloud components copy-bundled-python` and set `CLOUDSDK_PYTHON` |
| 2 | 2026-12-01 | Setup | `gcloud billing accounts list` returned `invalid_grant` | gcloud login had expired (ADC was still valid) | `gcloud auth login` |
| 3 | 2026-12-01 | P1 | `terraform apply` failed: `terraform-gcp-sa@terraform-practice-487023 ... does not have storage.buckets.create` | A user-level `GOOGLE_APPLICATION_CREDENTIALS` env var pointed at an old practice-project service account key, overriding the ADC login and the new project | Cleared the variable for the Terraform session (`Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS`) so Terraform used the user ADC |
| 4 | 2026-12-01 | P1 | `terraform plan` failed with "Too many command line arguments" | Windows PowerShell splits an unquoted `-var-file=../x.tfvars` argument at the dot | Quote the argument: `'-var-file=../terraform.tfvars'` |
| 5 | 2026-12-01 | P1 | `terraform validate` failed: `account_id ("cicd") must be between 6 and 30 characters` | Service account IDs need at least 6 characters | Renamed to `cicd-deployer` |
| 6 | 2026-12-01 | P1 | `terraform apply` failed on one resource: `Service account service-...@gcp-sa-logging.iam.gserviceaccount.com does not exist` while granting the log sink write access to a BigQuery dataset | The log sink's writer identity is created with the sink and takes a short time to propagate, so the IAM grant raced it | Waited under a minute and re-ran plan and apply; only the one failed resource remained and it succeeded. Terraform is idempotent, so a retry is safe |
| 7 | 2026-12-01 | P4 | `bq ls <dataset>` crashed with "You have encountered a bug in the BigQuery CLI" (`OSError: [Errno 22]` in `format_time`) | Bug in bq 2.1.28 on Windows while formatting a table's expiration time | Queried `INFORMATION_SCHEMA.TABLES` with `bq query` instead |
| 8 | 2026-12-01 | P4 | The `export_errors` table appeared in `gke_system_logs` with 68 rows of `invalid_schema` for `k8s_container` logs | Sink `gke-logs-to-bigquery` also exported kube-system container logs. Every container writes to the shared `stdout` table, and the JSON from `install-cni` conflicted with the schema BigQuery had inferred | Removed the kube-system container clause from the sink filter in Terraform (control-plane, node, pod and event logs have their own tables). See the featured incident |
| 9 | 2026-12-01 | P5 | Right after `terraform apply`, `curl http://136.82.131.17/` returned connection failures (HTTP 000) for about 2 minutes, then 404, then 200 | Normal global load balancer propagation: the forwarding rule, URL map and backends finish programming at different times. Backends were already `HEALTHY` | Polled until 200. Not a fault; documented so the assessor waits 3–5 minutes after the LB layer is applied |
| 10 | 2026-12-01 | P7 | `scripts/run-queries.ps1` failed: `FATAL Flags parsing error: Unknown command line flag ' 01. Application error count...'` | `bq query` treats an argument starting with `--` (an SQL comment) as a flag | Pass the SQL on stdin: `$sql \| bq query ...` |
| 11 | 2026-12-01 | P8 | Creating the Grafana BigQuery data source was not possible: `GET /api/plugins/grafana-bigquery-datasource/settings` returned 404 | The BigQuery plugin is not preinstalled on a new Grafana Cloud stack (Cloud Monitoring is built in) | Installed it with `POST /api/plugins/grafana-bigquery-datasource/install`; it appeared after 1–2 minutes (v3.4.8). Documented in docs/grafana.md |
| 12 | 2026-12-01 | P8 | `terraform apply` failed: `failed to create folder: [409] a folder with the same UID already exists`, and the folder was not in the state | The Grafana provider created the folder but the request was retried or its response lost, so Terraform did not record it | `terraform import grafana_folder.sre sre-assessment`, then plan and apply again (1 dashboard remained) |
| 13 | 2026-12-01 | P9 | After the failover test, `terraform plan` on `03-workloads` showed 4 in-place changes | GKE adds a `cloud.google.com/neg-status` annotation to each Service; Terraform wanted to remove it | Added `lifecycle { ignore_changes = [metadata[0].annotations["cloud.google.com/neg-status"]] }` to the Service; plan is clean (exit code 0) |
| 14 | 2026-12-01 | P9 | `terraform plan` failed: `Error acquiring the state lock ... 412` | An earlier plan I cut short by piping it into `Select-Object -First` left a lock in the GCS bucket | Confirmed no Terraform process was running, read the numeric lock ID from the error, ran `terraform force-unlock -force <ID>`. (The ID in the lock file is a GUID, but the GCS backend needs the numeric one.) |
| 15 | 2026-12-01 | P9 | After scaling the primary apps to 0 and back, the primary NEG still listed the two old pod IPs as `UNHEALTHY`, next to the new healthy ones, minutes later | The NEG controller refuses to sync when the endpoint count reaches zero (`SyncNetworkEndpointGroupFailed ... cannot be zero`), so it attached new endpoints but never detached the old ones | No customer impact (the LB skips unhealthy endpoints). Documented in docs/security-ha-dr.md: prefer cordon or removing the backend over scaling to zero |
| 16 | 2026-12-01 | P9 | `scripts/verify.ps1` reported three BigQuery checks as FAIL while the data existed | My helper function was named `Bq`; PowerShell is case-insensitive, so `bq` inside it called the function recursively | Renamed it `Get-BqScalar`; all 18 checks pass |
| 17 | 2026-12-01 | Gap work (secrets demo) | The Workload Identity proof Job failed in both clusters: `/bin/sh: syntax error: unexpected word (expecting "do")` and the identity line printed empty, while the token request worked | The module file had Windows (CRLF) line endings, and Terraform copied the carriage returns into the shell script, so `do\r` did not match and the metadata URL was corrupted | Wrapped the script in `replace(..., "\r", "")` so it runs identically on LF or CRLF checkouts; the plan replaced only the two throwaway Jobs. Both clusters then printed RESULT: PASS |
| 18 | 2026-12-01 | Gap work (DNS) | The new `verify.ps1 -Domain` DNS checks failed although `nslookup` and HTTP by name worked | My loop variable `$name` was shadowed by the `Check` function's own `$name` parameter (same class of bug as issue 16), so the check looked up its own label text | Renamed the loop variable to `$fqdn`; all 21 checks pass |
| 19 | 2026-12-01 | Gap work (HTTPS) | Certificate showed `ACTIVE`, but every HTTPS request failed for about 1.5 minutes: curl `schannel: failed to receive handshake`, status `000` | Google's edge needs a short time to pick up a newly active certificate. The forwarding rule, proxy, SSL policy and certificate were all correct (checked with `gcloud` before changing anything). | Did not change the configuration; polled until HTTPS answered 200 at 12:34:39. Documented the timeline: about 8 min to `ACTIVE`, about 1.5 min more to serve |
| 20 | 2026-12-01 | Gap work (docs) | A grep for "HTTP only" exposed a corrupted row in `docs/security-ha-dr.md`: the Alerting row had swallowed the old TLS row | In my replacement helper, a `+` between PowerShell command arguments does not concatenate; the second half was silently dropped | Repaired the row (Alerting, TLS and Deletion protection rows), checked the other tables for similar damage, and now build replacement text in parentheses |
| 21 | 2026-12-01 | Gap work (Cloud Armor) | Right after the policy was attached, attack-looking test requests showed no verdict in the logs (no `previewSecurityPolicy` field), as if the rules did nothing | The policy takes about 3 to 4 minutes after the backend update to reach the edge. The stored policy was already correct (4 rules, right expressions, preview on). | Checked the policy with `gcloud`, then sent a tagged request every 2 minutes; verdicts appeared from the first request after 12:53. Discarded the early test results and repeated the whole test |
| 22 | 2026-12-01 | Gap work (Cloud Armor) | My log parser reported 1 entry instead of 708, and an empty table | Windows PowerShell 5.1 `ConvertFrom-Json` returns a JSON array as one object; `@()` does not unroll it | Piped through `ForEach-Object { $_ }` to enumerate the entries; counts then matched (708 of 708) |
| 23 | 2026-12-01 | Gap work (Cloud Armor) | A `gcloud logging read` with a timestamp filter returned 0 entries and `Unparseable filter ... token ':'` | Windows PowerShell strips the double quotes around the timestamp before `gcloud` sees them (the same cause as the quoted Terraform resource addresses earlier) | Escaped the quotes as `\"` in the filter; the count then matched (1,508 entries for 1,503 requests) |
| 24 | 2026-12-01 | Gap work (Cloud Armor) | After enforcing, query `08_cloud_armor_decisions.sql` would have shown no new blocks | It filtered on the preview fields, which are empty once rules are enforced | Rewrote it to read the enforced fields (verified in the BigQuery schema first) and re-ran it: 4 SQL injection, 3 XSS and 90 rate-limit blocks, matching my tests |
| 25 | 2026-12-01 | Gap work (Cloud Trace) | During the canary rollout the in-cluster probe counted 2 failed requests of 2,454 (curl code 000); the load balancer logged `client_disconnected_before_any_response` at about 5 s | The old v1 pods being killed had no `preStop` hook, so they stopped without a drain; each stalled request began within seconds of an old pod being killed. A plausible link, not proven. | Reported the exact number instead of claiming zero downtime. Added a per-cluster `preStop` drain for the new pods; the first v1 to v2 transition cannot benefit from it. Next: shift traffic away from a cluster before rolling it |
| 26 | 2026-12-01 | Gap work (Cloud Trace) | Rolling the secondary raised `FailedScheduling: Insufficient cpu`, the autoscaler added a node, and two old pods were `Preempted` | The single node was at 88% CPU requests (831m of 940m); surge pods did not fit, and system pods (kube-dns) have higher priority than the apps | Service stayed up (`maxUnavailable = 0`, other cluster, autoscaler). Open item: pre-provision a second node or roll one app at a time before the primary rollout |
| 27 | 2026-12-01 | Gap work (Cloud Trace) | Traces reached Cloud Trace, but the spans showed no cluster, pod or service name | The Google exporter forwards resource attributes only when `resource_regex` is set, and the pods are not detected as a Google resource type | Recorded as a known gap in D12; fix is a resource regex in the exporter (needs a new image) |
| 28 | 2026-12-01 | Gap work (Cloud Trace) | `build-push.ps1` stopped at "NativeCommandError" on Docker's progress text | I had added `2>&1` when calling the script; its `$ErrorActionPreference = "Stop"` then treated Docker's normal stderr output as an error | Ran it without the redirect; the build and push worked |

## Featured incident (draft): log export silently dropping entries

Status: fix applied; export errors stopped after the last row at 04:19 UTC. That is encouraging but not conclusive proof, because `install-cni` only logs at node start and the fix was applied after that. The P6 traffic runs (about 3,900 requests) produced no new export errors.

**Symptom.** While verifying that logs reached BigQuery, a table named `export_errors` had appeared in the `gke_system_logs` dataset. Nothing had alerted; the export "worked" for application logs, but the GKE system sink was rejecting entries.

**Impact.** 68 `kube-system` container log entries (all from `install-cni`) were not exported between 04:12 UTC and the fix. Application logs were unaffected because they export to a separate dataset. The risk was higher volume of silently lost logs once more system containers were running.

**Detection.** The `export_errors` table is created by Cloud Logging when a sink cannot write an entry. It was found by listing the dataset's tables (`INFORMATION_SCHEMA.TABLES`) after the `bq ls` command crashed (see issue 7), not by an alert.

**Investigation.**
```sql
-- What failed, and where?
SELECT sink, schemaErrorDetail, resourceType, COUNT(*) AS n, MIN(timestamp) AS first_seen
FROM `sre-assessment-516401-d6.gke_system_logs.export_errors`
GROUP BY 1, 2, 3 ORDER BY n DESC;
-- -> gke-logs-to-bigquery | invalid_schema | k8s_container | 68

-- Which container?
SELECT JSON_VALUE(logEntry,'$.resource.labels.namespace_name') AS ns,
       JSON_VALUE(logEntry,'$.resource.labels.container_name') AS container,
       COUNT(*) AS n
FROM `sre-assessment-516401-d6.gke_system_logs.export_errors`
GROUP BY 1, 2 ORDER BY n DESC;
-- -> kube-system | install-cni | 68
```

**Root cause.** Cloud Logging writes every container's stdout into one shared `stdout` table. The sink's filter included all `kube-system` containers, and the JSON payload of `install-cni` did not match the schema BigQuery had already inferred for that table, so those entries were rejected as `invalid_schema`.

**Fix.** Removed the `kube-system` container clause from the sink filter in `terraform/01-foundation/logging.tf` and applied it. Control-plane, node, pod and event logs have their own tables and are unaffected.

**Prevention.**
- Each sink writes to its own dataset, so one noisy source cannot affect application logs. This design already contained the damage.
- Check `export_errors` after any new sink or new log source, and add a Cloud Monitoring alert on log-based metric `logging.googleapis.com/exports/error_count`. **Not yet created.**
- Error Reporting had already surfaced this problem on its own, as a group named "Cloud Logging sink configuration error". Nobody was watching it, which is the real gap: an alert or a routine look at Error Reporting would have caught it without querying BigQuery.
