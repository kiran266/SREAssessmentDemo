<#
.SYNOPSIS
  Runs every query of every dashboard panel through the Grafana API and reports whether each returns data.
.DESCRIPTION
  Tests all four dashboards by default. A panel passes if every one of its queries returns rows. A panel
  that returns nothing is accepted only when the dashboard defines a "no value" message for it (for example
  "No export errors in this period"), because an empty result is the correct state there. Exits 1 on any
  error or unexpected empty panel.
.PARAMETER GrafanaUrl
  Grafana stack URL.
.PARAMETER TokenFile
  File containing a Grafana service account token (kept outside the repo).
.PARAMETER DashboardUid
  One or more dashboard UIDs to test.
.PARAMETER Cluster
  Value for the platform dashboard's cluster variable (All, gke-primary or gke-secondary). The other
  dashboards are tested with their variable set to All.
#>
param(
    [string]$GrafanaUrl = "https://earnestspaghetti54.grafana.net",
    [string]$TokenFile = "$env:USERPROFILE\.grafana\token.txt",
    [string[]]$DashboardUid = @("sre-platform", "sre-cluster-health", "sre-network-edge", "sre-audit"),
    [string]$Cluster = "All",
    [string]$From = "now-3h"
)

$ErrorActionPreference = "Stop"
$token = (Get-Content $TokenFile -Raw).Trim()
$headers = @{ Authorization = "Bearer $token"; "Content-Type" = "application/json" }
$problems = 0

foreach ($uid in $DashboardUid) {
    $dash = (Invoke-RestMethod -Uri "$GrafanaUrl/api/dashboards/uid/$uid" -Headers $headers).dashboard
    $clusterValue = if ($uid -eq "sre-platform") { $Cluster } else { ".*" }
    "== $($dash.title)  ($uid)"

    foreach ($panel in $dash.panels) {
        $allowEmpty = [bool]$panel.fieldConfig.defaults.noValue
        $parts = @()
        $worst = "OK"
        foreach ($t in $panel.targets) {
            $q = ($t | ConvertTo-Json -Depth 20).Replace('$cluster', $clusterValue) | ConvertFrom-Json
            $q | Add-Member -NotePropertyName intervalMs -NotePropertyValue 60000 -Force
            $q | Add-Member -NotePropertyName maxDataPoints -NotePropertyValue 500 -Force
            $body = @{ queries = @($q); from = $From; to = "now" } | ConvertTo-Json -Depth 30
            try {
                $result = Invoke-RestMethod -Method Post -Uri "$GrafanaUrl/api/ds/query" -Headers $headers -Body $body
                $r = $result.results.($t.refId)
                $frames = @($r.frames)
                $rows = 0
                foreach ($f in $frames) { if ($f.data.values.Count -gt 0) { $rows += @($f.data.values[0]).Count } }
                if ($r.error) { $state = "ERROR: $($r.error)"; $worst = "BAD" }
                elseif ($rows -gt 0) { $state = "OK" }
                elseif ($allowEmpty) { $state = "EMPTY (expected)"; if ($worst -eq "OK") { $worst = "EMPTY" } }
                else { $state = "NO DATA"; $worst = "BAD" }
                $parts += ("{0}:{1} series={2} points={3}" -f $t.refId, $state, $frames.Count, $rows)
            }
            catch {
                $msg = $_.ErrorDetails.Message
                if ($msg -and $msg.Length -gt 200) { $msg = $msg.Substring(0, 200) }
                $parts += ("{0}:FAILED {1}" -f $t.refId, $msg)
                $worst = "BAD"
            }
        }
        if ($worst -eq "BAD") { $problems++ }
        "{0,-3} {1,-62} {2}" -f $panel.id, $panel.title, ($parts -join " | ")
    }
}

""
if ($problems -eq 0) { "All panels returned data (or an expected empty state)." } else { "$problems panel(s) failed."; exit 1 }
