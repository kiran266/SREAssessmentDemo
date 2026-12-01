<#
.SYNOPSIS
  Applies every Terraform layer in order, pausing for confirmation before each apply.
.PARAMETER ProjectId
  GCP project ID.
.PARAMETER AlertEmail
  Address for the alert notifications (layer 06-alerts). Required.
.PARAMETER AutoApprove
  Skip the confirmation prompts.
.NOTES
  Prerequisites (see docs/setup-guide.md): gcloud login, terraform/terraform.tfvars, and for the last layer
  the Grafana token and key files in ~/.grafana. Images must be pushed (scripts/build-push.ps1) before layer 03.
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [string]$AlertEmail = "",
    [switch]$AutoApprove
)

$ErrorActionPreference = "Stop"
Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue

$root = Join-Path $PSScriptRoot "..\terraform"
$bucket = "$ProjectId-tfstate"
$varFile = "-var-file=../terraform.tfvars"
if (-not $AlertEmail) { throw "Pass -AlertEmail <address>; layer 06-alerts needs a notification address." }
$env:TF_VAR_alert_email = $AlertEmail

function Run($dir, $init) {
    Push-Location (Join-Path $root $dir)
    try {
        terraform init -input=false -reconfigure @init
        if ($LASTEXITCODE -ne 0) { throw "init failed in $dir" }
        terraform validate
        if ($LASTEXITCODE -ne 0) { throw "validate failed in $dir" }
        terraform plan $varFile -input=false -out=tfplan
        if ($LASTEXITCODE -ne 0) { throw "plan failed in $dir" }
        if (-not $AutoApprove) {
            $answer = Read-Host "Apply layer $dir? (yes/no)"
            if ($answer -ne "yes") { throw "stopped before applying $dir" }
        }
        terraform apply -input=false tfplan
        if ($LASTEXITCODE -ne 0) { throw "apply failed in $dir" }
    }
    finally { Pop-Location }
}

# 00-bootstrap keeps local state because it creates the state bucket.
Push-Location (Join-Path $root "00-bootstrap")
terraform init -input=false
terraform apply -input=false $varFile -auto-approve:$AutoApprove
Pop-Location

foreach ($layer in "01-foundation", "02-clusters") {
    Run $layer @("-backend-config=bucket=$bucket", "-backend-config=prefix=$layer")
}

Write-Host "Building and pushing images"
& (Join-Path $PSScriptRoot "build-push.ps1") -ProjectId $ProjectId

foreach ($layer in "03-workloads", "04-lb", "06-alerts", "07-security-demo", "08-dns") {
    Run $layer @("-backend-config=bucket=$bucket", "-backend-config=prefix=$layer")
}

Write-Host "The load balancer needs 3-5 minutes before it serves traffic."
Write-Host "Layer 05-observability needs ~/.grafana/token.txt, ~/.grafana/grafana-reader-key.json and the BigQuery plugin;"
Write-Host "see docs/grafana.md, then run:  cd terraform/05-observability; terraform init ...; terraform apply"
