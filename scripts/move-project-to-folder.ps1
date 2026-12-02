<#
.SYNOPSIS
  Moves the project into the SRE-Assessment folder (a one-time step; the project itself is not managed by Terraform).
.DESCRIPTION
  Uses the Resource Manager API method projects.move, because this gcloud version has no "projects move" command.
  Needs resourcemanager.projects.move on the project and on the destination folder. Safe to re-run: it does nothing
  if the project is already in the folder.
.PARAMETER ProjectId
  The project to move.
.PARAMETER FolderId
  Numeric ID of the destination folder (the folder_id output of terraform/00-bootstrap).
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [Parameter(Mandatory = $true)][string]$FolderId
)

$ErrorActionPreference = "Stop"
$headers = @{ Authorization = "Bearer $(gcloud auth print-access-token)"; "Content-Type" = "application/json" }

$parent = (Invoke-RestMethod -Headers $headers -Uri "https://cloudresourcemanager.googleapis.com/v3/projects/$ProjectId").parent
if ($parent -eq "folders/$FolderId") { "Project $ProjectId is already in folder $FolderId."; return }

$op = Invoke-RestMethod -Method Post -Headers $headers `
    -Uri "https://cloudresourcemanager.googleapis.com/v3/projects/${ProjectId}:move" `
    -Body (@{ destinationParent = "folders/$FolderId" } | ConvertTo-Json)

for ($i = 0; $i -lt 24; $i++) {
    Start-Sleep -Seconds 5
    $state = Invoke-RestMethod -Headers $headers -Uri ("https://cloudresourcemanager.googleapis.com/v3/" + $op.name)
    if ($state.done) {
        if ($state.error) { throw "Move failed: $($state.error.message)" }
        "Moved $ProjectId into folder $FolderId."
        gcloud projects get-ancestors $ProjectId --format="table(type,id)"
        return
    }
}
throw "Timed out waiting for the move operation $($op.name)."
