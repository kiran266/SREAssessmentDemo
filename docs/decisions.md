# Decision log

Why things were done the way they were, written down while the reasoning is fresh. Each entry says what was decided, why, what was rejected, and what it costs. New decisions go at the bottom; do not rewrite old ones. Change a status instead and add a new entry.

Status values: **Accepted** (in force), **Proposed** (agreed in principle, not built yet), **Superseded** (replaced by a later entry).

| # | Decision | Status |
|---|---|---|
| D1 | Commit and tag a baseline before any gap work | Accepted |
| D2 | Close gaps with new Terraform layers; do not edit working layers | Accepted |
| D3 | Alerts: three signals, load balancer 5xx threshold 2%, email channel | Accepted |
| D4 | Secret Manager + Workload Identity demo runs in both clusters | Accepted (built and verified) |
| D5 | Plan, review, then apply for every change | Accepted |
| D6 | Repository access for the assessor | Superseded by D19 |
| D7 | Real Dev, Ops and SRE members, addresses kept out of git | Accepted |
| D8 | Register a domain in Cloud Domains; manage its zone in Terraform with prevent_destroy | Accepted |
| D9 | Which other resources deserve deletion protection | Accepted (static IP and state bucket applied) |
| D10 | HTTPS with a managed certificate; redirect only the domain names, in two phases | Original domain-only redirect superseded by D20 |
| D11 | Cloud Armor WAF policy, preview first, then enforce all three rules | Accepted (enforcing) |
| D12 | Cloud Trace with OpenTelemetry, canary on the secondary cluster first | Accepted (both clusters rolled; follow-ups open) |
| D13 | Monitor Cloud Armor denies: one log-based metric, three alerts, one dashboard panel | Accepted |

---

## D1. Commit and tag a baseline before any gap work

- **Context:** Phases P1-P9 were verified live (18 checks pass) but nothing was in git. Closing the remaining gaps means touching a working environment.
- **Decision:** Commit everything and tag it `baseline-working` (the tag is the reference; its commit hash changed once when the local planning documents were removed from the history).
- **Why:** It gives an exact known-good point. `git checkout baseline-working` restores the code that produced the verified results, so any gap work can be abandoned without losing the working state.
- **Alternatives rejected:** Keep working without a commit (no rollback). Commit without a tag (the point is hard to find later).
- **Checks done first:** `.gitignore` excludes state, tfvars, keys and kubeconfig. A scan of the tracked files found no private keys, Grafana tokens or Google API keys.
- **Consequence:** A git identity is set for this repository only (not global).

## D2. Close gaps with new Terraform layers; do not edit working layers

- **Context:** The assessment is judged on what already works: endpoint, dashboard, queries, troubleshooting story.
- **Decision:** Each gap gets its own layer with its own state prefix (`06-alerts`, `07-security-demo`). Existing layers `00` to `05` are not changed unless a gap strictly requires it (HTTPS and Cloud Armor in `04-lb`, behind a variable and previewed first).
- **Why:** A mistake in a new layer cannot break layers that work. A new layer is removed with one `terraform destroy`. A drift check of all six layers (evidence `10-terraform-validate.txt`) showed no drift, so the starting point is clean.
- **Alternatives rejected:** Add everything to the existing layers (simpler file count, but any error risks the live endpoint).
- **Consequence:** More folders to explain. `apply-all.ps1` and `teardown.ps1` must learn about each new layer.

## D3. Alerts: three signals, load balancer 5xx threshold 2%, email channel

- **Context:** The brief asks for monitoring with alerting. None existed.
- **Decision:** Three alert policies in `06-alerts`, all notifying one email channel:
  1. Load balancer 5xx ratio above **2%** for 5 minutes.
  2. More than 3 container restarts in 10 minutes in `app-a` or `app-b`.
  3. Any log-sink export error (the featured incident, so the alert now covers it).
- **Why these three:** user-facing errors, an unstable workload, and a broken log pipeline. Together they cover the failure classes seen in this project.
- **Why 2%:** the owner chose a strict threshold. The initial proposal was 15%.
- **Known trade-off:** the demo apps return deliberate errors (`/error`, `/items/99`), giving 3-9% 5xx during load tests. The 2% alert therefore fires while load runs, and stays quiet when idle. It is a live alerting demo, but it is not suitable as a real production threshold on these apps. The load balancer metric cannot exclude the intentional error paths.
- **Alternatives rejected:** 15% (quiet during load but would miss a partial failure); paging integrations such as PagerDuty (not free tier, no value for the assessment).
- **Consequence:** Alert emails go to the project owner. The channel's verification status was blank in the API; a test notification has not been sent.

## D4. Secret Manager + Workload Identity demo runs in both clusters

- **Context:** Workload Identity is configured for `app-a` and `app-b`, but Secret Manager is unused and no key-less access has been demonstrated.
- **Decision:** A new layer `07-security-demo` creates two secrets (`demo-api-key` and `demo-forbidden`), one Google service account `secrets-demo`, and a Kubernetes namespace, service account and one-shot Job in **both** clusters. The Job proves: (a) the pod identity is `secrets-demo`, (b) it reads `demo-api-key` (HTTP 200), (c) it is refused `demo-forbidden` (HTTP 403), (d) no key file exists in the pod. Output is saved as `12-secrets-workload-identity.txt`.
- **Why both clusters:** In a DR event the secondary must work with no new setup. Proving key-less secret access there, before an incident, is the claim that matters. The extra cost is about zero.
- **Why it works in both with one identity:**
  - Secret Manager secrets use *automatic replication* and are global, not per cluster.
  - The Workload Identity member is `<project>.svc.id.goog[namespace/serviceaccount]`. It is keyed on namespace and name, not on a cluster, so one `workloadIdentityUser` binding serves both clusters.
- **Least privilege:** `secretAccessor` is granted on the single secret `demo-api-key`, not on the project.
- **Risks accepted, with mitigations:**
  - *Regional pinning:* a secret pinned to one region would be lost with that region. Mitigation: automatic replication.
  - *Shared trust:* any cluster in this project with a service account of the same namespace and name gets the same access. Acceptable here because both clusters are ours. For production use a separate project per environment, or unique names.
  - *Drift between clusters:* namespace and service account are created from one loop for both clusters, so they cannot diverge.
  - *Runtime dependency:* an app that reads a secret on every request turns a Secret Manager blip into an outage. Real apps should read at startup or cache.
  - *IAM propagation:* a new binding can take 1-2 minutes, so the first run can give a false 403. Re-run; do not change code.
- **Placeholders:** the secret values are obvious fakes (`not-a-real-secret`). They are in Terraform state, in a private bucket.
- **Test image:** `curlimages/curl`, a small public image. It calls the metadata server and the Secret Manager REST API directly, so no client library or key is needed. Fallback if Docker Hub rate-limits: Google's `google-cloud-cli` image.
- **Alternatives rejected:** Primary cluster only (does not support the DR claim). Mounting secrets as files through the Secret Manager CSI driver (more moving parts than needed to prove the access model). Project-wide `secretAccessor` (too broad).
- **Cost:** about $0. Secret Manager's free tier covers 6 active versions and 10,000 accesses a month; this uses 2 versions.
- **Outcome:** Built as 13 resources in layer `07-security-demo` plus the module `modules/secrets-demo-cluster`. Both clusters printed `RESULT: PASS` (identity `secrets-demo@...`, allowed secret HTTP 200, other secret HTTP 403, no key file). Evidence: `12-secrets-workload-identity.txt`. One real bug on the way (CRLF line endings in the Job script), logged as issue 17 in `troubleshooting.md`. The allowed read retried 0 times, so the feared IAM propagation delay did not occur.

## D5. Plan, review, then apply for every change

- **Decision:** For each layer I show the `terraform plan` summary and wait for approval before `apply`. After each apply, `scripts/verify.ps1` runs to confirm the 18 existing checks still pass.
- **Why:** The live environment is the deliverable. A review step and a regression check make surprises visible immediately and cheaply.
- **Consequence:** Slower than applying straight away. Accepted deliberately.

## D6. Repository access for the assessor

- **Status:** Superseded by D19. The details below record the decision and repository state at the time; see D19 for current access and publication status.
- **Options considered:** private repo with a collaborator; a zip of the repository; a public repo.
- **Decision and why:** private, because a public copy would expose the project ID, organization ID, load balancer IP, domain, Grafana URL, your admin IP and email address (no secrets), and because the repository contains the employer's assessment text. Anything published cannot be taken back.
- **Correction to my first recommendation:** I suggested a *read-only* collaborator. On a repository owned by a personal account GitHub only allows **write** access for collaborators (read-only needs an organization-owned repository), so the assessor can push and change things. Remove them when the assessment ends.
- **Audit done before deciding (current files and the full local history):** no private keys, tokens or API keys anywhere; tfvars, state and key files were never committed; the Dev and Ops addresses are not in the repository. Two findings: three saved plan files (`tfplan-a`, `tfplan-b`, `tfplan-full`) had been captured in local checkpoint snapshots because the old `.gitignore` covered only `tfplan` and `*.tfplan`, now fixed with `tfplan*`; and the problem statement file is tracked.
- **Where it stood when this decision was recorded:** `kiran266/SREAssessment` already existed but was **public**, not empty (an "Initial commit", a branch and a pull request created by an assistant) and used SHA-256 hashes, so it could not receive this SHA-1 history. It was not touched. At that time, a new private, empty repository was still needed.
- **Rules for any later push:** explicit refs only; verify privacy with `curl https://api.github.com/repos/<owner>/<repo>` (it must say `Not Found` when unauthenticated); redact the admin IP, organization ID and email first if the audience grows beyond the assessor.

## D7. Real Dev, Ops and SRE members, addresses kept out of git

- **Context:** The role sets for Dev, Ops and SRE existed in `01-foundation/iam.tf`, but the member lists were empty, so no one held them. The only human was the project Owner.
- **Decision:** Bind one real member to each role set by filling `team_members`: Dev and Ops use two other people's Google accounts, and SRE uses the project owner. Result: 9 bindings.
- **Why real accounts, not only my own:** Owner already has every permission, so SRE roles on the same account prove nothing. Using different accounts for Dev and Ops shows real separation of duties.
- **Where the addresses live:** In the gitignored `terraform/terraform.tfvars` only. The committed repository still shows empty lists and placeholders, and evidence files mask the two other people's addresses.
- **What was checked:** the live IAM policy lists exactly the intended roles per member, and the role definitions show only the SRE set can create or delete clusters. `verify.ps1` still passed 18 of 18.
- **Not done, on purpose:** signing in as the Dev or Ops accounts to test denial (needs their credentials), and Policy Troubleshooter (its API is not enabled, and enabling it changes the project).
- **Risks accepted:** the two members hold project-level roles with no expiry until teardown or removal. The org policy that restricts member domains did not block these addresses. Production would use groups, per-environment projects, and time-bound elevation for `container.admin` and `monitoring.admin`.
- **Consequence:** these bindings are in `01-foundation` state, so they are removed when that layer is destroyed or the project is deleted. Remove the two accounts after the assessment if you keep the project.

## D8. Register a domain in Cloud Domains; manage its zone in Terraform with prevent_destroy

- **Context:** The brief starts the traffic flow at DNS (customer hits `www.yourapp.com`, Cloud DNS maps it to the load balancer IP). We had only a raw IP, and a Google-managed HTTPS certificate needs a real domain.
- **Decision:** Register `sreassessment-demo.com` through Cloud Domains ($12 a year, one-year commitment, auto-renew on). Layer `08-dns` imports the zone and adds A records for the apex and `www` pointing at the reserved static IP, read from the `04-lb` state.
- **Why Cloud Domains:** Domain, zone and name servers are in one project, and the wizard set the name servers and DNSSEC itself. Alternatives were a domain already owned (none), another registrar (an extra manual name-server step), or a free name service (no real DNS control).
- **Why import instead of create:** The registration wizard had already created the zone `sreassessment-demo-com` and pointed the domain at its name servers. Creating a second zone would have produced different name servers and left the domain pointing at an empty zone. The import changed only the description and two labels.
- **Name choice:** `example.com` names cannot be registered (reserved), and `.dev` and `.app` endings are on the browser HSTS preload list, which forces HTTPS and would have made the HTTP-only endpoint unreachable by name.
- **prevent_destroy on the zone:** Recreating a zone can assign different name servers, which would silently break the domain. A destroy of this layer now fails with "Instance cannot be destroyed" (tested with `plan -destroy`).
- **Teardown consequence:** `teardown.ps1` removes only the two A records (so they do not point at a released IP) and keeps the zone and the registration. The domain is a yearly charge until cancelled in Cloud Domains. I have not verified whether deleting the project would remove the registration.
- **Cost:** domain about $12 a year (already paid); Cloud DNS about $0.20 a month per zone plus about $0.40 per million queries.
- **Checked:** the name resolves to the load balancer IP from Google's public resolver and from the zone's own name server; all four URLs return HTTP 200 by name; `verify.ps1 -Domain` passes 21 of 21 checks. Evidence: `14-dns.txt`.
- **Bug found on the way:** the new DNS check in `verify.ps1` failed because the loop variable `$name` was shadowed by the `Check` function's own `$name` parameter. Renamed to `$fqdn`.
- **Still open:** HTTPS. DNS is the prerequisite and is now in place.

## D9. Which other resources deserve deletion protection

- **Status:** Accepted for the static IP and the state bucket (applied); the rest of the table is the documented production guidance. The DNS zone was protected under D8.
- **Principle:** protect what is **hard or impossible to recreate**, or where recreation **breaks something outside Terraform** (a domain, a name server list, a customer's bookmarks). Do not protect what is cheap to rebuild, because protection also blocks intentional teardown.
- **Current state in the code:** clusters have `deletion_protection = false`; the log datasets set `delete_contents_on_destroy = true`; the state bucket's `force_destroy` defaults to true (versioning is on).

| Resource | Protect? | Reasoning | Side effect on teardown |
|---|---|---|---|
| Static load balancer IP (`04-lb`) | **Yes** | The DNS records, any certificate and customer allow-lists depend on it. A recreated address is a new IP, so the domain points nowhere until DNS changes and caches expire. | Full teardown needs the flag removed first |
| Terraform state bucket (`00-bootstrap`) | **Yes** (`prevent_destroy` and `force_destroy = false`) | Losing the state means Terraform forgets what it manages and may orphan or duplicate resources. Versioning helps but is not a backup. | Kept already by `teardown.ps1`; stricter flags make that deliberate |
| Managed HTTPS certificate (item 3, not built) | No; use `create_before_destroy` instead | A replaced certificate can be pending for up to an hour. Protection would block needed changes; create-before-destroy avoids the outage. | None |
| Log datasets in BigQuery | Production yes; here no | Logs are incident evidence and cannot be regenerated. Here they expire after 14 days and the load can be replayed. | Would need `delete_contents_on_destroy = false` and a flag change |
| GKE clusters | Production yes (`deletion_protection = true`); here no | Deleting a cluster removes nodes and workloads; rebuild takes about 10 minutes. | Teardown would need a variable switch |
| Real secrets in Secret Manager | Production yes | A deleted secret cannot be recovered. The demo secrets hold placeholders. | None here |
| Project itself | Production yes (a lien) | A lien blocks project deletion. For an assessment you want to delete the project at the end. | Would block final cleanup |
| Cloud Domains registration | Not possible in Terraform here | It is not managed by Terraform. It already has a transfer lock and auto-renew. | Cancel manually |
| Images in Artifact Registry, log sinks, alert policies, DNS A records, service accounts | No | Cheap to rebuild from code | None |

- **Decision:** protect the static IP and the state bucket only. Clusters, datasets and secrets stay unprotected because teardown is a deliberate part of the assessment; the production settings are the table above.
- **What was changed:**
  - `04-lb`: `prevent_destroy = true` on the static IP `sre-lb-ip`. Code only; the plan showed no changes.
  - `00-bootstrap`: `prevent_destroy = true` on the state bucket, and the `state_force_destroy` default changed from true to false. The one in-place change that applied was that flag (a Terraform-side setting; the bucket itself did not change). My earlier "no changes" forecast was wrong on this point because of the `force_destroy` default.
- **Tested:** a full `terraform plan -destroy` is blocked in `04-lb`, `00-bootstrap` and `08-dns` with "Instance cannot be destroyed". Drift check of those three layers is clean and `verify.ps1` passes 21 of 21.
- **Teardown consequence:** `teardown.ps1` removes the rest of the load balancer by targeting each resource except the IP, and leaves the IP (a small idle charge, roughly the figure in `cost-and-teardown.md`). `-ReleaseProtected` lifts the protection for that run only and restores the file afterwards. The state bucket and DNS zone are never destroyed by the script.
- **Bug found by testing before relying on it:** the targeted destroy failed with "Invalid target" because Windows PowerShell strips the quotes in addresses such as `app["app-a"]`. Fixed by escaping them; the retest listed 6 resources to destroy and not the IP. The destroy itself was never run, so `teardown.ps1` is still untested end to end.

## D10. HTTPS with a managed certificate; redirect only the domain names, in two phases

- **Context:** The brief lists SSL termination at the edge. The endpoint was HTTP only until the domain existed (D8).
- **Decision:** A Google-managed certificate for `sreassessment-demo.com` and `www.sreassessment-demo.com`, an HTTPS proxy that **reuses the existing URL map**, a port-443 forwarding rule on the same static IP, and an SSL policy with a minimum of TLS 1.2 (MODERN profile). All of it lives in `04-lb/https.tf`, behind `enable_https`, so no existing resource is edited.
- **Why a managed certificate:** free, renews itself, and needs no private key handling. Alternatives rejected: a self-signed certificate (browser warnings), `sslip.io` (unverified), a certificate bought elsewhere (cost, manual renewal).
- **Why reuse the URL map:** HTTPS routing is guaranteed to match HTTP routing.
- **Two phases:** phase 1 adds HTTPS and leaves port 80 alone; phase 2 adds the redirect, gated by a variable, and only after HTTPS has been verified. Reason: a 301 is cached by browsers, so the redirect must never point at an HTTPS path that does not work yet.
- **Phase 2 design, chosen because of a trap found in the code:** a blanket redirect would send `http://136.82.131.17/` to `https://136.82.131.17/`, where the certificate (issued for the domain names) does not match, breaking the IP URL and 5 existing checks. So port 80 gets its **own** URL map that redirects only the two domain hosts (301, path and query kept) and serves everything else (the IP) exactly as today. A redirect rule in the existing map would also fire for HTTPS and loop. The cost: the route rules exist in two maps.
- **Phase 1 result:** 4 resources added, 0 changed. Certificate ACTIVE about 8 minutes after the apply, and HTTPS answered about 1.5 minutes after that. All six HTTPS URLs return 200 with a verified certificate (Google Trust Services, valid to 2027-03-01, TLS 1.3 negotiated); forced TLS 1.2 works; forced TLS 1.1 failed on the client (not independent proof of the server policy). Port 80 unchanged. `verify.ps1 -Domain` passes 24 of 24. Evidence: `16-https.txt`.
- **Phase 2 result:** 1 added, 1 changed, 0 destroyed. The redirect took effect about 3 minutes after the apply (longer than expected). Domain names return 301 to HTTPS with path and query kept; Google writes the target with an explicit `:443`, which is harmless. The IP stays on HTTP with 200, HTTPS is unchanged, drift is clean after the variable default was set to true (without that, the next plain plan would have switched the redirect off), and `verify.ps1` passes 24 of 24. Rollback is `redirect_http_to_https = false`; browsers cache a 301, which is acceptable while HTTPS works.
- **Not done:** HSTS (hard to undo, and a mistake can lock browsers out), a redirect for the raw IP, HTTPS from the load balancer to the pods.
- **Cost:** about $0 (the certificate is free; the extra forwarding rule is probably in the same billing block, unverified against billing).

## D11. Cloud Armor WAF policy, preview first

- **Context:** The brief lists WAF (Cloud Armor) threat inspection. The endpoint is public over HTTPS (D10) with no request filtering.
- **Decision:** One policy `sre-armor-policy`, attached to both backend services, in `04-lb/armor.tf` behind `enable_armor`. Rules: SQL injection (preconfigured `sqli-v33-stable`, sensitivity 1), cross-site scripting (`xss-v33-stable`, sensitivity 1) and a 600 requests per minute per-IP rate limit, plus the required default allow. The WAF rules and the rate rule start in **preview**, which evaluates and logs but never blocks.
- **Why preview first:** a wrong rule would hit real traffic, and the project has real-looking traffic (the load generator, the intentional `/error` and `/items/99` paths). Preview shows what would be blocked before anything is.
- **Why sensitivity 1:** the least aggressive level, to keep false positives down.
- **Rate rule (changed after the first apply):** I first kept it in preview permanently because earlier heavy load runs reached about 1,000 requests a minute from one IP. You then asked for it to be enforced as well. The default load generator (4 workers) sends about 500 a minute, which fits under the limit, so I enforced it and documented that heavier tests will see 429s.
- **Scope of the change:** it edits two working resources (the backend services gain a `security_policy` attribute). That is why it is gated: with `enable_armor = false` the plan shows no changes, and switching it off detaches and deletes the policy.
- **Cost, corrected:** I first said "well under $1 for a few days". From Google's price list (Cloud Armor Standard, pay as you go) it is about $5 a month per policy plus about $1 a month per rule plus $0.75 per million requests, which is about $0.35 a day with 4 rules, roughly $2 for five days. Billing was not checked. Teardown removes the policy together with the load balancer, so the charge stops.
- **Result:** 1 added, 2 changed, 0 destroyed. After the policy propagated, the logs showed the right verdict for every test: both SQL injection payloads flagged by rule 1000 (OWASP 942100), both XSS payloads by rule 1010 (OWASP 941100), 86 of a 700-request burst flagged by the rate rule, and no flag on normal requests or the intentional error paths. Everything was still served (200, or the app's own 500 and 404). Query `08_cloud_armor_decisions.sql` shows the same in BigQuery. Evidence: `17-cloud-armor.txt`. `verify.ps1` passes 24 of 24 and the layer shows no drift.
- **Propagation:** the policy took about 3 to 4 minutes after the backend update to start evaluating requests. My first two tests ran too early and were discarded and repeated.
- **Enforcement (second apply, 0 added, 1 changed, 0 destroyed):** after a dry run in preview (1,503 realistic requests, zero flags from any rule), all three rules were enforced. It took effect about 2 minutes after the apply. Results: all four attack payloads got 403 (also one over plain HTTP by IP); a 700-request burst got 611 served and 89 denied with 429, then service recovered on its own after the window (no ban); normal and intentional-error requests were unchanged; the load balancer logged 703 requests in the burst window (613 served, 90 denied) and app-a logged exactly 613, so denied requests never reach the apps. `verify.ps1` passes 24 of 24 and the drift check is clean.
- **Trade-offs now in force:** false positives are possible in future (none seen); one IP shares a single 600-per-minute limit, so heavier load tests from one machine get 429s and any users behind a shared NAT would share it; the limit is approximate.
- **Query 08 fix:** it originally read only the preview fields, which stop being populated once rules are enforced. Rewritten to read the enforced fields (BigQuery had already added them, including the matched OWASP rule IDs).
- **Follow-up requested (not done yet): monitoring on Cloud Armor denies.** Natural pieces: a log-based metric counting enforced DENY outcomes per rule (1000, 1010, 1020), an alert policy on a spike, and a Grafana panel. Needs its own plan and approval.
- **Risks left:** false positives once enforced; the policy only covers traffic through the load balancer; preconfigured rules reduce risk and do not replace secure code.

## D12. Cloud Trace with OpenTelemetry, canary on the secondary cluster first

- **Context:** Metrics say *that* something is slow and logs say *what* happened in one component, but nothing showed *where* time went across app-a, its call to app-b and the network. The brief lists tracing. The Cloud Trace API and the `cloudtrace.agent` role were already in place.
- **Decision:** Instrument both apps with OpenTelemetry (FastAPI server spans, httpx client spans, the Google Cloud Trace exporter, Google trace-context propagation so apps join the trace ID the load balancer assigns). New image tag `v2`; `v1` stays in the registry. Tracing is off unless `TRACING_ENABLED=true`, and any setup failure is caught, so it can never stop the app serving.
- **Choices you made:** 25% sampling, and the trace ID added to app log lines (so a trace links to its logs and load balancer logs join app logs).
- **Design details:** health probes create no spans; the ASGI receive/send child spans are excluded (they tripled the span count for no information); sampling is `TraceIdRatioBased`, so every service in a trace makes the same decision. At about 1.3 spans per request, even a constant 1,000 requests a minute at 25% stays well under the free tier (2.5 million spans a month, then $0.20 per million, confirmed on Google's pricing page).
- **Rollout design:** a per-cluster image tag (`image_tag_secondary`) so the secondary can run `v2` while the primary stays on `v1`. A 10-second `preStop` drain was added per cluster (`pre_stop_drain_seconds`), off for the primary until its turn, so the canary did not touch the primary.
- **Tested locally first** under the cluster's restrictions (non-root, read-only filesystem, no capabilities): tracing off behaves exactly as v1; tracing on without credentials logs a warning and keeps serving; a trace propagates from app-a through its outgoing call into app-b with correct parent and child spans.
- **Availability was measured, not assumed.** A probe inside the secondary cluster (`observability/load-test/rollout-probe.yaml`) sent about 4 requests a second through the load balancer during the rollout: **2 failed out of 2,454 (0.08%)**, both stalls that hit the probe's 5-second timeout, with none before and none in the roughly 1,500 requests after. This is **not zero**, and the docs must not say "zero downtime". The service stayed up and the load balancer shifted some traffic to the primary.
- **Findings from the rollout (the useful part):**
  - *Capacity:* the secondary's single node was at 88% CPU requests, so surge pods could not schedule, the autoscaler added a second node, and two old pods were preempted by system pods.
  - *No drain for the first transition:* the old v1 pods have no `preStop` hook, so the first v1 to v2 change can never benefit from it. Both stalled requests started within seconds of old pods being killed (plausible link, not proven).
  - *Slower start:* v2 takes about 8 s to be ready against about 3 to 4 s for v1 at the same CPU limit on an idle machine, and 24 to 35 s in the contended cluster, against a liveness probe that gives up after about 35 s. Restarts stayed at 0, but the margin is thin.
  - *Overhead:* about 20 MiB more memory and a few millicores per pod, well inside the limits.
- **Result:** both v2 apps log `tracing enabled`, and traces were read back from the Cloud Trace API: `/call-b` shows app-a (147 ms), its outgoing call to `app-b.app-b.svc.cluster.local/items` (51 ms) and app-b (2.2 ms) as a parent/child chain. `verify.ps1` passes 24 of 24 and Terraform matches the live state (`image_tag_secondary` defaults to `v2`). Evidence: `18-cloud-trace-canary.txt`.
- **Known gap:** spans carry the project and HTTP details but **not the cluster, pod or service name**, because the exporter forwards resource attributes only when a regex is set. In a two-cluster setup that is exactly the detail you want. Fix: pass a resource regex to the exporter (needs a new image).
- **Not done / open before rolling the primary:**
  1. Fix the missing cluster labels (new image, say `v3`).
  2. Add a `startupProbe` so a slow start cannot trigger the liveness probe.
  3. Give the nodes headroom for the rollout (a second node in advance, or roll one app at a time), because the same capacity squeeze applies to the primary.
  4. Consider shifting traffic away from the cluster being rolled at the load balancer, so users never see the stalls, with a probe to prove it.
  5. Then roll the primary (and the secondary again if the image changes), measured the same way.
- **Costs and side effects:** the autoscaler's second secondary node costs a few cents an hour while it exists and should scale back down when idle; `v2` images add pennies of registry storage.
- **Rollback:** set `image_tag_secondary` to `v1` and apply. The extra ConfigMap keys are ignored by v1.

### D12 update: the primary was rolled (you chose "roll the primary now as it is, with measurement")
- **Done:** both apps in the primary moved to `v2` with the `preStop` drain, one app at a time (two targeted applies) to keep the CPU squeeze small. The code defaults now match the live state (`image_tag = v2`, `image_tag_secondary = null`, `pre_stop_drain_seconds_primary = 10`) and the plan shows no changes. Evidence: `19-cloud-trace-primary-rollout.txt`.
- **Measured result:** 7 of 2,568 requests failed (0.27%): five 5-second stalls and two 503s (`failed_to_connect_to_backend`, refused in 13 to 29 ms). None before 20:32:10 and none in the last 4 min 44 s. **Worse than the secondary canary (0.08%), and not zero.**
- **Cause (strong for the 503s, plausible for the stalls):** the failures sit right next to old, hook-less pods being killed (the two 503s came within about a second of the last old app-b pod being killed). This is exactly the drain race the `preStop` hook is meant to close, but the old pods had no hook, so the first transition could not use it.
- **The "one app at a time" tactic did not remove the CPU squeeze:** FailedScheduling, a scale-up and one preemption (app-a, by kube-dns) still happened. The first step had no failures; the second did.
- **What I would do differently next time (not done):** shift traffic away from the cluster being rolled at the load balancer (capacity scaler 0 on its NEG) so users never see the transition; add a `startupProbe`; add node headroom first; and fix the exporter's resource regex so spans carry the cluster name. The new pods already have the drain hook, so the next rolling update has a better chance, but that is untested.
- **Cost side effect:** both clusters now have 2 nodes (the autoscaler added them). They are not removed immediately; a few cents an hour per extra node.
- **Honesty note for the presentation:** do not call this a zero-downtime rollout. Say it stayed available and that 0.1 to 0.3% of probe requests failed during the transition, with the cause identified.

## D13. Monitor Cloud Armor denies: one log-based metric, three alerts, one dashboard panel

- **Context:** Cloud Armor now enforces (D11), but a block was visible only to someone querying the logs. Nobody would be told about an attack, or about the WAF blocking legitimate users.
- **Decision:** In `06-alerts`, one log-based metric `sre_armor_decisions` (every request evaluated by the policy, labelled by outcome, rule and backend), three alert policies on the existing email channel, and a seventh Grafana panel from the same metric. Thresholds (you accepted the proposal): **A** more than 5 WAF denies (rules 1000 and 1010) in 5 minutes; **B** more than 20 rate-limit denies (rule 1020) in 5 minutes; **C** denies above 5% of all requests for 10 minutes.
- **Why one metric for everything:** the ratio alert (C) needs a numerator and a denominator from the same metric type, and the panel and the alerts then show the same numbers.
- **Why alert C exists:** the main risk of enforcing a WAF is blocking real users. A sustained high share of denies is the symptom, and the alert text says how to go back to preview (`armor_enforce = false`, see D11).
- **Why the Grafana panel uses Cloud Monitoring, not BigQuery:** BigQuery lags by minutes; the metric shows denies within about a minute.
- **Result:** applied (4 added, then the panel as 1 in-place change). The metric counts matched my test traffic exactly (6 SQL injection, 6 XSS, 90 rate-limit denies). Alerts A and B opened 4 minutes after the traffic and closed on their own about 6 minutes later; during 13 minutes of traffic at about 50% denies, A opened again and **C opened** about 13 minutes after the start. All 7 dashboard panels return data. Evidence: `20-armor-monitoring.txt`.
- **Mistakes on the way, kept on the record:**
  1. The first alert filters used the log's resource type (`http_load_balancer`); Monitoring attaches the metric to `l7_lb_rule`. Found by reading the descriptor.
  2. Two ratio-test runs "failed" because of **my own script** (a case-insensitive variable collision: `$b` overwrote `$B`), and I first wrongly blamed the network. The load balancer saw none of the failed requests, which was the clue.
  3. I worried that the alerts would never close when no denies produce no data, and planned a fix (missing-data handling plus auto-close). You declined, and the data showed I was wrong: they closed by themselves in about 6 minutes. The code was returned to match what is live.
- **Known limits:** alert emails were not confirmed in an inbox and the channel's verification status is blank; at the last check, A and C were still open and expected to close by themselves; thresholds are guesses for a demo, not tuned values; a single noisy client behind a shared IP can trigger A or B.
- **Cost:** about $0. Alert policies are free until Google's new alerting charge on September 1, 2027; the metric has a handful of series. I have not verified how log-based metrics are billed.
- **Rollback:** remove `armor-monitoring.tf` and apply `06-alerts`; revert panel 7 in the dashboard template and apply `05-observability`.

## D14. Define state, backups and recovery, and map the brief to what was built
- **Context:** The brief says state handling and backups are "to be defined", and it names products (MCI, GKE Ingress, regional clusters, mesh, NAT) that the build replaces or omits. The existing docs had a short state section and did not say which deviations were deliberate.
- **Decision:** `docs/security-ha-dr.md` now lists every kind of state with where it lives, how it is protected, how it is restored and what loss is tolerated. It also lists assets that are out of band (not in Terraform), objectives with measured versus estimated figures, and a recovery runbook. `docs/architecture.md` has a "brief, built, why" table for each deviation.
- **Weakest point found while writing it:** layer 00's own state is a local file with no backup. The recovery is a `terraform import` of the bucket, documented but not exercised.
- **Stale claim fixed:** the HA table said the rolling update was "not tested". It was measured in D12 and is not zero-downtime.
- **Not done:** no state copy job, no cross-region copy, no restore drill. Recovery figures marked as estimates were not timed.

## D15. Network logging, a central log bucket, and what was left out (Private Service Access, Cloud NAT)
- **Context:** The brief asks for VPC, firewall and ingress logs, centralized logging sinks, Private Service Access and Cloud NAT. Only load balancer and container logs were exported, and nothing recorded network traffic.
- **Decision (added, in `01-foundation`):**
  - VPC flow logs on all three subnets: 5-minute aggregation, 50% sampling, all metadata.
  - Logging on the three firewall rules defined in `firewall.tf`.
  - A fourth BigQuery dataset and sink, `network_logs`, added as one entry in the existing `log_exports` map.
  - A central log bucket `sre-central-logs` (30 days) with a sink for audit logs and anything at WARNING or above. Routine container logs are not copied there, because routing one entry to several buckets can be billed more than once.
- **Decision (left out, on purpose):**
  - **Private Service Access:** it is a VPC peering for managed services that live in Google's network (Cloud SQL, Memorystore, AlloyDB). None are used. What lets nodes reach Google APIs privately is Private Google Access, which is already on for every subnet; the brief's wording blurs the two. Adding an unused peering would only tick a box, and it is awkward to delete.
  - **Cloud NAT:** skipped at your decision. The nodes have public IPs and would not use it, and making them private means recreating both clusters, which is not additive. The `enable_nat` switch stays off.
- **Result:** applied (6 added, 6 changed, 0 destroyed). All 8 other layers show no drift, and `verify.ps1` passes 25 of 25 (its sink check was rewritten for 4 BigQuery sinks plus the central one, and a `network_logs` row check was added). Firewall entries reached Logging within 3 minutes and BigQuery shortly after (about 4,000 hits in 30 minutes, all health checks). Entries reached the central bucket. No export errors appeared. Evidence 22.
- **Surprise:** the first VPC flow entry appeared about **27 minutes** after the change, not the 5 minutes the interval suggests. I polled for it and was close to treating it as a failure before it arrived. At capture time only `gke-secondary` flow records were in BigQuery.
- **Known limits:**
  - Flow counts are 50% samples, not totals.
  - The four firewall rules GKE created itself have logging off.
  - Project-level sinks only; no organization-level aggregated sink.
  - The central bucket's cost was not measured (volume is small and the first 50 GiB a month per project is free).
  - If this layer is destroyed, the central log bucket enters Google's deletion wait and its name cannot be reused immediately.
- **Rollback:** revert the `.tf` changes in `01-foundation` and apply. Nothing else depends on these resources, and no data is lost except the exported network logs.

## D16. Four Grafana dashboards: node health, HPA events, network and edge, audit
- **Context:** The brief lists node health, HPA scaling events, and ingress, load balancer, firewall and VPC logs under observability. The single dashboard had 7 panels and none of those. Phase 2 had made flow and firewall logs available, and the node metrics and HPA events already existed.
- **Decision:** Three new dashboards next to the Platform Overview, all in Terraform (`05-observability/dashboards.tf`, `for_each` over three templates): **Cluster health and scaling** (9 panels), **Network and edge** (7) and **Audit and control plane** (5), 21 new panels and 28 in all. The Platform Overview got a dropdown linking all four and a Cloud Trace link, and nothing else changed.
- **Choices:**
  - **No per-IP panels, and masked audit principals.** The repo is shared with the assessor and screenshots are public in the repo, and D6 already removed the admin IP. User addresses are masked in the SQL (first two characters plus the domain); service accounts and non-email identities such as `kubelet-nodepool-bootstrap` are shown as they are.
  - **System controllers excluded from the audit table** (over 99% of events), and the audit chart uses a log axis so the rest stays visible.
  - **The 2.4 GB apiserver table is read only for `timestamp` and `severity`.** All BigQuery panels together scan about 31 MB per refresh (dry runs). New dashboards refresh every 5 minutes.
  - **HPA events and scale-up decisions use fixed 24-hour and 7-day windows**, because rescales are rare and a 3-hour window is usually empty.
  - **Cluster selector:** on the health dashboard it filters by cluster name. On the network dashboard it shows cluster names but filters on the backend zone, because LB metrics carry `backend_scope` and the LB logs only carry the backend pod IP.
- **Verification:** `scripts/test-dashboard.ps1` was rewritten to test every query of every panel on all four dashboards through the Grafana API, and to fail on a real error. All 28 panels return data; one is empty by design (log export errors, none in 3 hours). `verify.ps1` passes 25 of 25. Layers 01 to 08 show no drift. A load test drove `app-a` in gke-primary from 2 to 4 pods and back, and the events appear in the HPA table. Evidence 23.
- **Mistakes on the way, kept on the record:**
  1. I wrote that all 20 candidate metrics had live data. Two had none, and several "1 series" results were really empty (PowerShell 5.1 counts `@($null)` as 1). Caught by re-checking with a 3-hour window and by testing every panel query before applying (issue 35).
  2. I wrote that load balancer logs and metrics "are not per cluster, so a variable would silently filter nothing". That was wrong: Monitoring metrics carry the backend zone and the logs carry the backend pod IP. I only checked after you asked, then added the selector to the network dashboard.
  3. I treated the pod startup metric as a distribution (issue 36).
  4. Reading the first screenshots, I found three defects: an empty-looking column that was just off the edge of a narrow table, `kubelet` being masked like an email, and a firewall-drops description claiming a flat line meant nothing was blocked. All three were fixed with a second apply (0 added, 3 changed).
- **Known limits:**
  - Node CPU and memory panels show use, not requests, so they do not show the 88% requests pressure seen in rollouts.
  - The firewall-drops panel shows a steady 0.2 to 0.8 packets a second per node. The cause was not investigated.
  - Pod startup time is sparse because it only reports when pods start.
  - With a single cluster selected, requests that reached no backend (about 3%) drop out of the network panels.
  - The screenshots include Grafana's page chrome (navigation and assistant bar) because the renderer did not hide it.
  - There are no alerts on node health, HPA or firewall drops; only the dashboards.
- **Cost:** about $0 for Grafana (free tier) plus a small BigQuery scan, 31 MB per refresh while a dashboard is open.
- **Rollback:** remove `dashboards.tf` and the links block in `dashboard.json.tmpl`, then apply `05-observability`.

## D17. Resource hierarchy: an SRE-Assessment folder between the organization and the project
- **Context:** The brief lists "Resource hierarchy (Folder, Project)". The project sat directly under the organization, with no folder. The architecture doc said it was unchecked whether the account could create one.
- **What I found first (read-only):** the account holds Organization Admin, Org Policy Admin, Project Mover and Project Creator on the organization, but **not** `folders.create`: Organization Admin does not include it. It could grant itself the role, because it can edit the organization's IAM policy.
- **Decision:** One folder, `SRE-Assessment`, created in Terraform in `00-bootstrap` (new optional variable `organization_id`, passed as `TF_VAR_organization_id` and null by default, so accounts without an organization simply get no folder). It has `deletion_protection` and `prevent_destroy`. The project is moved in once with `scripts/move-project-to-folder.ps1`.
- **Why not manage the project in Terraform:** importing it would let Terraform plan to delete the project. The folder is managed; the one-time move is scripted and idempotent.
- **Steps, in order:** temporary `folderCreator` grant on the organization (narrowest role that can create folders); apply (1 added, 0 changed, 0 destroyed); move; grant removed. The account's organization roles are back to the same 8 as before. The creator received `folderAdmin` and `folderEditor` on the new folder automatically.
- **Result:** ancestry is project, then folder, then organization. **The 6 effective org policies are identical before and after**, including the key-creation override. `verify.ps1` 25 of 25, all 28 dashboard panels return data, both endpoints return HTTP 200, and layers 01 to 08 show no drift. The org and folder IDs are redacted in the evidence (as in D6). Evidence 24.
- **Mistake on the way:** my Terraform output told the operator to run `gcloud projects move`, which does not exist in this gcloud version. I had not run it first. The move was done through the Resource Manager API and the output was replaced by the script (issue 37).
- **Known limits:**
  - The folder adds no function by itself. IAM is still bound on the project, and there are no folder-level policies or aggregated sinks.
  - The folder survives `teardown.ps1`, so a clean rebuild needs it to exist (or `organization_id` left unset).
  - The temporary org-level IAM grant and the move are outside Terraform, so they are in the setup guide.
  - A move was not tested in reverse.
- **Not done, on request:** the other governance items in the Phase 4 list (documenting the guardrails, folder-level IAM, an aggregated sink, Shared VPC) were left alone. The Shared VPC reasoning is already in `architecture.md`.
- **Cost:** $0.
- **Rollback:** move the project back to the organization (the same API call with the organization as destination), then delete the empty folder by hand.

## D18. v3 release: span labels, startup probe, Cloud Profiler and a real secret read by App A
- **Context:** Four gaps remained in the running apps: spans did not say which cluster they came from, there was no startup probe, Cloud Profiler was "not done", and the main apps did not use Secret Manager. The v1 to v2 rollouts had also not been zero-downtime (D12), so this release doubled as a second measurement.
- **Decision:** One image tag, `v3`, for both apps, with everything new behind a per-cluster Terraform switch (`v3_features_enabled`, `v3_features_enabled_primary`) so the secondary could be the canary while the primary stayed untouched:
  1. **Span labels:** `CloudTraceSpanExporter(resource_regex=r"^(k8s|service)\..*")`. The apps already set the resource attributes, but the exporter drops them unless this is given (proven offline: no labels without it).
  2. **startupProbe:** GET `/healthz` every 2 s, up to 30 failures. Needed because v3 starts in about 8 s at 0.25 CPU (the Profiler import adds about 4 s).
  3. **Cloud Profiler:** the agent starts in both apps; failure is logged and ignored. The package has no Python 3.12 wheel, so the images are built in two stages (issue 38).
  4. **Secret read:** `07-security-demo` creates `app-a-api-token` with **no version in Terraform** (a value in Terraform would be in the state), and `secretAccessor` for `app-a-runtime` on that one secret. The value was added with `gcloud` (random 32 characters, written without a trailing newline, never printed). App A reads `versions/latest` at startup through the metadata server (Workload Identity, no key file), keeps it in memory, and exposes only status through `/config-check`. A failed read is logged without the response body and the app keeps serving.
- **What the secret is and is not:** it is a real read through a real identity, but **nothing uses the value**. I chose status-only over having App A pass it to App B (App B would need to validate it, which is more change). Do not describe it as "used".
- **Testing before any apply:** a fake metadata and Secret Manager server in containers: loads (version 3, length 16), 403 with the secret text in the body (no leak), metadata unreachable (serves after about 1 s), not configured. Memory at the 192 MiB limit: 54 MiB with tracing and the Profiler imported.
- **Rollout and result:**
  - Secondary canary (apply 01:26 UTC, in-cluster probe at about 4 requests/s): **0 of 2,697 failed.**
  - Primary (apply 01:38 UTC): **0 of 2,718 failed.**
  - Previous rollouts: 2 of 2,454 and 7 of 2,568. The earlier analysis blamed old pods without the `preStop` hook, nodes at 88% CPU requests and a kube-dns preemption. The old pods now had the hook and the nodes had headroom, which is consistent with that explanation but does **not** prove it.
  - **This is one rollout per cluster.** At 95% confidence the failure rate is below about 0.11%. It is evidence, not a guarantee, so docs and the presentation do not say "zero-downtime".
- **Checks:** all pods Ready with 0 restarts, secret loaded (version 1, length 32, matching what was written) in both clusters, span labels in Cloud Trace for both clusters and both apps, memory 60 to 90 MiB against 192, `verify.ps1` 25 of 25, drift check clean on all 9 layers (03-workloads defaults now v3 with both switches on, so code matches live). Evidence 25.
- **Cloud Profiler: only half verified.** The project''s Profiler API calls were all HTTP 200 (253 calls from 8 pods), and every pod logged "profiler started". The Profiler API has no list call, so **I did not see a profile**; that needs Console, Profiler.
- **Known limits:**
  - The HPA scaled app-a up during each rollout (issue 40), not fixed.
  - Image size in the registry was not measured (about 420 MB uncompressed locally).
  - After a clean rebuild the secret has no version, so App A reports `loaded: false` until someone adds one and restarts the pods (setup guide).
  - `build-push.ps1` defaulted to tag v1 although the deployed default was v2, then v3. Fixed (issue 41) but not yet proven by a rebuild.
  - Sampling is still 25%, so 7 of 8 requests have no trace.
- **Mistakes on the way, kept on the record:** I redirected `build-push.ps1` output and hit a known trap (issue 39); I first wrote a test that failed because a file already existed and ran the previous test again; my first registry size lookup returned 0 and I reported it as unmeasured rather than guessing.
- **Cost:** about $0. Profiler is free, one Secret Manager secret with one version is inside the free tier, and extra pods during rollouts last minutes.
- **Rollback:** set `image_tag` to `v2` (kept in the registry) and both `v3_features_enabled` variables to false, then apply `03-workloads`. The secret can stay.

## D19. Current repository publication and assessor access

- **Status:** Current as of this documentation review.
- **Where it stands:** `kiran266/SREAssessmentDemo` is **public**. An unauthenticated GitHub API request returned HTTP 200 and reported `private: false`. Local `main` and `origin/main` both point to `a435677`; the remote branch was verified. Only `main` was pushed; the local tags and `refs/agents/*` were not pushed.
- **Assessor access:** The assessor can clone the public repository without a collaborator invitation.
- **Visibility consequence:** Public access exposes the pushed Git history and its contents, not only the current files. The privacy considerations recorded in D6 therefore apply to the currently published repository.
- **Verification:** `git rev-parse HEAD`, `git rev-parse origin/main`, and `git ls-remote --heads origin main` returned the same commit, `a435677f016df5e7f96252c4d012620be1934537`.

## D20. Redirect every public HTTP request to canonical HTTPS

- **Status:** Configuration and read-only plan reviewed; Terraform apply is pending separate approval.
- **Context:** D10 redirected HTTP requests for the apex and `www` hostnames, but requests sent to the load balancer IP or any other host still reached app-a over plaintext HTTP.
- **Decision:** Keep the port-80 listener only as a redirect. Its URL map redirects every host to `https://www.sreassessment-demo.com`, preserves path and query, and never selects an application backend. HTTPS continues using the existing application URL map and certificate.
- **Reason:** The certificate does not cover the raw IP, so redirecting to a fixed canonical hostname avoids sending clients to an HTTPS URL with an invalid IP certificate. Removing port 80 entirely was rejected because the redirect supports old HTTP links and users who type an HTTP URL.
- **Security boundary:** The redirect secures the application URL after the client follows it; it does not encrypt the initial HTTP request or protect it from interception. TLS from the load balancer to pods remains out of scope.
- **Verification required before apply:** Terraform plan must show only the expected change to the HTTP redirect URL map. After apply and propagation, verify raw IP, apex, `www`, and an unexpected host all return a redirect to the canonical HTTPS host with path/query retained; verify HTTPS endpoints still return 200 with a valid certificate; confirm no public HTTP request returns app content.
- **Rollback:** Restore the prior HTTP URL map only if required. Because redirects may be cached, rollback should be treated as an exceptional recovery action.

## D21. Profiler screenshots, alert-email evidence, and current repository revision
- **Status:** Evidence and documentation updated.
- **Context:** D18 recorded that a Profiler profile had not been viewed, and D3/D13 recorded that alert email delivery had not been confirmed. Redacted screenshots were later added to `docs/evidence/26-*`.
- **Profiler evidence:** App A's screenshot shows 109 CPU profiles with the version filter set to “All versions”; it does not prove that those profiles are v3-only. App B's screenshot shows 108 CPU profiles with the filter set to `v3`. The README now links both screenshots and distinguishes those claims.
- **Alert evidence:** A redacted email screenshot confirms that at least one Cloud Armor alert email reached the inbox. It does not establish delivery for every alert policy or notification.
- **Repository status:** Following the evidence commit, local `main` and `origin/main` are at `e263b2baec7446e4c9e3d25810e5d049f73c4979`. D19's `a435677` reference records the earlier verification; the README now reports the current revision.
- **Evidence:** `docs/evidence/26-profiler-app-a-redacted.png`, `docs/evidence/26-profiler-app-b-redacted.png`, and `docs/evidence/26-cloud-alert-email-redacted.png`.