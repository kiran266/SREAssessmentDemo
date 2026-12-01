<#
.SYNOPSIS
  Destroys everything in reverse order of creation. Requires typing the project ID to confirm.
.NOTES
  After destroying, delete the local Grafana key and token files, revoke the Grafana service account, and
  optionally restore the org policy (see docs/cost-and-teardown.md).
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectId
)

$ErrorActionPreference = "Stop"
Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue

$typed = Read-Host "This DESTROYS the clusters, load balancer, datasets and registry in '$ProjectId'. Type the project ID to continue"
if ($typed -ne $ProjectId) { throw "Project ID did not match; nothing was destroyed." }

$root = Join-Path $PSScriptRoot "..\terraform"
$bucket = "$ProjectId-tfstate"
$varFile = "-var-file=../terraform.tfvars"

# The DNS zone is protected (prevent_destroy) because a recreated zone can get different name servers and break the
# registered domain. Only the A records are removed, so they do not point at a released IP address.
Write-Host "=== removing DNS A records (the zone itself is kept)"
Push-Location (Join-Path $root "08-dns")
try {
    terraform init -input=false -reconfigure "-backend-config=bucket=$bucket" "-backend-config=prefix=08-dns"
    terraform destroy $varFile -input=false -auto-approve "-target=google_dns_record_set.apex" "-target=google_dns_record_set.www"
    if ($LASTEXITCODE -ne 0) { throw "removing DNS records failed; fix it and re-run" }
}
finally { Pop-Location }
foreach ($layer in "07-security-demo", "06-alerts", "05-observability", "04-lb", "03-workloads", "02-clusters", "01-foundation") {
    Write-Host "=== destroying $layer"
    Push-Location (Join-Path $root $layer)
    try {
        terraform init -input=false -reconfigure "-backend-config=bucket=$bucket" "-backend-config=prefix=$layer"
        terraform destroy $varFile -input=false -auto-approve
        if ($LASTEXITCODE -ne 0) { throw "destroy failed in $layer; fix it and re-run (it is safe to repeat)" }
    }
    finally { Pop-Location }
}

Write-Host "=== bootstrap (state bucket) is kept so the state history survives. To remove it too:"
Write-Host "    cd terraform/00-bootstrap; terraform destroy -var-file=../terraform.tfvars"
Write-Host "The DNS zone and the domain registration are kept on purpose. Cancel the domain in Cloud Domains if you no longer want it (it is a yearly charge)."
Write-Host "Next: delete ~/.grafana/grafana-reader-key.json and ~/.grafana/token.txt, and check Billing for leftovers."
