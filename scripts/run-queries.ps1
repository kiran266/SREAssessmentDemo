<#
.SYNOPSIS
  Runs every sample query in observability/bigquery and saves the results as evidence.
.PARAMETER ProjectId
  GCP project ID that holds the exported log datasets.
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [string]$OutFile = (Join-Path $PSScriptRoot "..\docs\evidence\06-bigquery-query-results.txt")
)

$ErrorActionPreference = "Continue"
Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue

$queryDir = Join-Path $PSScriptRoot "..\observability\bigquery"
"# BigQuery sample query results (captured $((Get-Date).ToUniversalTime().ToString('u')))" | Out-File $OutFile -Encoding utf8

foreach ($file in Get-ChildItem $queryDir -Filter *.sql | Sort-Object Name) {
    $sql = (Get-Content $file.FullName -Raw) -replace "PROJECT_ID", $ProjectId
    Write-Host "Running $($file.Name)"
    "`n## $($file.Name)" | Out-File $OutFile -Append -Encoding utf8
    $sql | bq query --project_id=$ProjectId --use_legacy_sql=false --format=pretty 2>&1 |
        Where-Object { $_ -notmatch "Waiting on bqjob" } |
        Out-File $OutFile -Append -Encoding utf8
}

Write-Host "Results saved to $OutFile"
