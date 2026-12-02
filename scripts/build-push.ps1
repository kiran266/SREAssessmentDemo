<#
.SYNOPSIS
  Builds both app images and pushes them to Artifact Registry.
.PARAMETER ProjectId
  GCP project ID.
.PARAMETER Region
  Artifact Registry region (default us-central1).
.PARAMETER Tag
  Image tag (default v3, the tag the 03-workloads layer deploys by default).
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [string]$Region = "us-central1",
    [string]$Tag = "v3"
)

$ErrorActionPreference = "Stop"

# A leftover service-account key variable overrides your own login; see docs/troubleshooting.md.
Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue

$registry = "$Region-docker.pkg.dev/$ProjectId/apps"
$appsDir = Join-Path $PSScriptRoot "..\apps"

Write-Host "Logging in to $Region-docker.pkg.dev"
gcloud auth print-access-token | docker login -u oauth2accesstoken --password-stdin "$Region-docker.pkg.dev"
if ($LASTEXITCODE -ne 0) { throw "docker login failed" }

foreach ($app in "app-a", "app-b") {
    $image = "$registry/${app}:$Tag"
    Write-Host "Building $image"
    docker build -t $image (Join-Path $appsDir $app)
    if ($LASTEXITCODE -ne 0) { throw "build failed for $app" }

    Write-Host "Pushing $image"
    docker push $image
    if ($LASTEXITCODE -ne 0) { throw "push failed for $app" }
}

Write-Host "Done. Images:"
gcloud artifacts docker images list $registry --include-tags
