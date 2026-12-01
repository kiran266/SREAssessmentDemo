<#
.SYNOPSIS
  Runs every panel query of the dashboard through the Grafana API and reports whether each returns data.
.PARAMETER GrafanaUrl
  Grafana stack URL.
.PARAMETER TokenFile
  File containing a Grafana service account token (kept outside the repo).
.PARAMETER DashboardUid
  UID of the dashboard to test.
#>
param(
    [string]$GrafanaUrl = "https://earnestspaghetti54.grafana.net",
    [string]$TokenFile = "$env:USERPROFILE\.grafana\token.txt",
    [string]$DashboardUid = "sre-platform",
    [string]$Cluster = "All",
    [string]$From = "now-3h"
)

$ErrorActionPreference = "Stop"
$headers = @{ Authorization = "Bearer $((Get-Content $TokenFile -Raw).Trim())"; "Content-Type" = "application/json" }
$dash = (Invoke-RestMethod -Uri "$GrafanaUrl/api/dashboards/uid/$DashboardUid" -Headers $headers).dashboard

foreach ($panel in $dash.panels) {
    $queries = foreach ($t in $panel.targets) {
        $t | ConvertTo-Json -Depth 20 | ConvertFrom-Json | ForEach-Object {
            if ($_.rawSql) { $_.rawSql = $_.rawSql -replace '\$cluster', $Cluster }
            $_
        }
    }
    $body = @{ queries = @($queries | ForEach-Object { $_ | Add-Member -NotePropertyName intervalMs -NotePropertyValue 60000 -Force -PassThru | Add-Member -NotePropertyName maxDataPoints -NotePropertyValue 500 -Force -PassThru }); from = $From; to = "now" } | ConvertTo-Json -Depth 30
    try {
        $result = Invoke-RestMethod -Method Post -Uri "$GrafanaUrl/api/ds/query" -Headers $headers -Body $body
        $frames = @($result.results.A.frames)
        $rows = 0
        foreach ($f in $frames) { if ($f.data.values.Count -gt 0) { $rows += @($f.data.values[0]).Count } }
        $err = $result.results.A.error
        $status = if ($err) { "ERROR: $err" } elseif ($rows -gt 0) { "OK" } else { "NO DATA" }
        "{0,-60} series={1,-3} points={2,-5} {3}" -f $panel.title, $frames.Count, $rows, $status
    }
    catch {
        $msg = $_.ErrorDetails.Message
        if ($msg.Length -gt 200) { $msg = $msg.Substring(0, 200) }
        "{0,-60} FAILED: {1}" -f $panel.title, $msg
    }
}
