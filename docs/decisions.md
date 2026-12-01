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
| D7 | Real Dev, Ops and SRE members, addresses kept out of git | Accepted |
| D6 | Repository access for the assessor | Open |

---

## D1. Commit and tag a baseline before any gap work

- **Context:** Phases P1-P9 were verified live (18 checks pass) but nothing was in git. Closing the remaining gaps means touching a working environment.
- **Decision:** Commit everything and tag it `baseline-working` (commit `449127b`).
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

- **Status:** Open. Nothing is pushed anywhere yet; the repository is local only.
- **Options:** private repo with the assessor as a read-only collaborator; a zip of the repository; a public repo.
- **Leaning:** private repo plus collaborator invite, zip as fallback. A public repo would expose the project ID, load balancer IP, Grafana URL and an email address (no secrets).
- **To decide:** ask the assessor which they prefer. Push once, after the gap work is tagged `gaps-closed`.

## D7. Real Dev, Ops and SRE members, addresses kept out of git

- **Context:** The role sets for Dev, Ops and SRE existed in `01-foundation/iam.tf`, but the member lists were empty, so no one held them. The only human was the project Owner.
- **Decision:** Bind one real member to each role set by filling `team_members`: Dev and Ops use two other people's Google accounts, and SRE uses the project owner. Result: 9 bindings.
- **Why real accounts, not only my own:** Owner already has every permission, so SRE roles on the same account prove nothing. Using different accounts for Dev and Ops shows real separation of duties.
- **Where the addresses live:** In the gitignored `terraform/terraform.tfvars` only. The committed repository still shows empty lists and placeholders, and evidence files mask the two other people's addresses.
- **What was checked:** the live IAM policy lists exactly the intended roles per member, and the role definitions show only the SRE set can create or delete clusters. `verify.ps1` still passed 18 of 18.
- **Not done, on purpose:** signing in as the Dev or Ops accounts to test denial (needs their credentials), and Policy Troubleshooter (its API is not enabled, and enabling it changes the project).
- **Risks accepted:** the two members hold project-level roles with no expiry until teardown or removal. The org policy that restricts member domains did not block these addresses. Production would use groups, per-environment projects, and time-bound elevation for `container.admin` and `monitoring.admin`.
- **Consequence:** these bindings are in `01-foundation` state, so they are removed when that layer is destroyed or the project is deleted. Remove the two accounts after the assessment if you keep the project.