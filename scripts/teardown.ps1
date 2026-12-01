<#
.SYNOPSIS
  Destroys everything in reverse order of creation. Requires typing the project ID to confirm.
.NOTES
  Protected resources (prevent_destroy): the DNS zone, the load balancer's static IP and the state bucket. By default
  the zone and the static IP are kept (only the DNS records and the rest of the load balancer are removed).
  -ReleaseProtected lifts the protection on the static IP so it is released too. It never touches the DNS zone or
  the state bucket; see docs/cost-and-teardown.md for those.
  After destroying, delete the local Grafana key and token files, revoke the Grafana service account, and
  optionally restore the org policy (see docs/cost-and-teardown.md).
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [switch]$ReleaseProtected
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
        if ($layer -eq "04-lb" -and -not $ReleaseProtected) {
            # The static IP is protected; destroy every other resource in the layer and leave the address.
            # Quotes inside addresses such as app["app-a"] must be escaped, or Windows PowerShell strips them.
            $targets = terraform state list | Where-Object { $_ -notmatch '^data\.' -and $_ -ne "google_compute_global_address.lb" } | ForEach-Object { "-target=" + ($_ -replace '"', '\"') }
            terraform destroy $varFile -input=false -auto-approve @targets
            Write-Host "Static IP sre-lb-ip kept (protected). It costs a little while unused; re-run with -ReleaseProtected to release it."
        }
        elseif ($layer -eq "04-lb") {
            # Lift the protection for this run only, and always restore the file afterwards.
            $main = Join-Path (Get-Location) "main.tf"
            $original = [IO.File]::ReadAllText($main)
            try {
                [IO.File]::WriteAllText($main, $original.Replace("prevent_destroy = true", "prevent_destroy = false"))
                terraform destroy $varFile -input=false -auto-approve
            }
            finally { [IO.File]::WriteAllText($main, $original) }
        }
        else {
            terraform destroy $varFile -input=false -auto-approve
        }
        if ($LASTEXITCODE -ne 0) { throw "destroy failed in $layer; fix it and re-run (it is safe to repeat)" }
    }
    finally { Pop-Location }
}

Write-Host "=== bootstrap (state bucket) is kept on purpose: it is protected and holds the state history."
Write-Host "    To remove it: edit terraform/00-bootstrap/main.tf (remove prevent_destroy), then"
Write-Host "    cd terraform/00-bootstrap; terraform destroy -var-file=../terraform.tfvars -var state_force_destroy=true"
Write-Host "The DNS zone and the domain registration are kept on purpose. Cancel the domain in Cloud Domains if you no longer want it (it is a yearly charge)."
Write-Host "Next: delete ~/.grafana/grafana-reader-key.json and ~/.grafana/token.txt, and check Billing for leftovers."
