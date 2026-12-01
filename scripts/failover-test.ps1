<#
.SYNOPSIS
  Failover test: takes one cluster's app backends offline and measures how long the global load balancer
  takes to move traffic to the other cluster, then restores them and measures recovery.
.DESCRIPTION
  1. Probes the LB once per second from this machine and records which cluster answered.
  2. Scales app-a and app-b to 0 in the chosen cluster (the HPA cannot scale from 0, so the cluster stays empty).
  3. Waits until the other cluster serves every probe, then scales back and waits for both clusters to serve again.
  The result is written to docs/evidence/08-failover-test.txt.
.PARAMETER LbIp
  Global load balancer IP.
.PARAMETER FailCluster
  kubectl context to take offline (default: primary, the cluster nearest to this machine).
.PARAMETER Replicas
  Replica count to restore (default 2).
#>
param(
    [Parameter(Mandatory = $true)][string]$LbIp,
    [string]$FailCluster = "primary",
    [int]$Replicas = 2,
    [string]$OutFile = (Join-Path $PSScriptRoot "..\docs\evidence\08-failover-test.txt")
)

$ErrorActionPreference = "Continue"
$log = [System.Collections.Generic.List[string]]::new()
function Note($msg) { $line = "{0}  {1}" -f (Get-Date).ToUniversalTime().ToString("HH:mm:ss"), $msg; Write-Host $line; $log.Add($line) }

function Probe {
    $out = curl.exe -s --max-time 4 -w "|%{http_code}" "http://$LbIp/a/" 2>$null
    $code = ($out -split '\|')[-1]
    $cluster = "none"
    if ($code -eq "200") { try { $cluster = ((($out -split '\|')[0]) | ConvertFrom-Json).cluster } catch {} }
    [pscustomobject]@{ Code = $code; Cluster = $cluster }
}

function Wait-Until($sb, $timeoutSec) {
    $start = Get-Date
    while (((Get-Date) - $start).TotalSeconds -lt $timeoutSec) {
        if (& $sb) { return [int]((Get-Date) - $start).TotalSeconds }
        Start-Sleep -Seconds 1
    }
    return -1
}

$other = if ($FailCluster -eq "primary") { "gke-secondary" } else { "gke-primary" }
$failName = if ($FailCluster -eq "primary") { "gke-primary" } else { "gke-secondary" }

Note "BASELINE: 10 probes"
$base = 1..10 | ForEach-Object { Probe; Start-Sleep -Milliseconds 500 }
Note ("baseline: " + (($base | Group-Object Cluster, Code | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join "; "))

Note "FAILURE: scaling app-a and app-b to 0 in $FailCluster"
$t0 = Get-Date
foreach ($app in "app-a", "app-b") { kubectl --context $FailCluster -n $app scale deployment $app --replicas=0 | Out-Null }

$errors = 0; $served = 0

# Count every failed probe from the moment the cluster is taken offline, not only after the first good answer.
$firstOther = Wait-Until {
    $p = Probe
    if ($p.Code -ne "200") { $script:errors++ }
    $p.Cluster -eq $other
} 300
Note "first response from $other after ${firstOther}s (failed probes so far: $errors)"

$stable = Wait-Until {
    $p = Probe
    if ($p.Code -ne "200") { $script:errors++ } else { $script:served++ }
    $p.Cluster -eq $other -and $script:served -ge 20
} 300
Note "all probes served by $other (failed probes during the whole failover window: $errors)"

Note "RESTORE: scaling back to $Replicas replicas in $FailCluster"
$t1 = Get-Date
foreach ($app in "app-a", "app-b") { kubectl --context $FailCluster -n $app scale deployment $app --replicas=$Replicas | Out-Null }
foreach ($app in "app-a", "app-b") { kubectl --context $FailCluster -n $app rollout status deployment $app --timeout=180s | Out-Null }
$podsReady = [int]((Get-Date) - $t1).TotalSeconds
Note "pods ready after ${podsReady}s"

$back = Wait-Until { (Probe).Cluster -eq $failName } 300
Note "first response from $failName after ${back}s (measured from restore)"

Note "FINAL: 10 probes"
$final = 1..10 | ForEach-Object { Probe; Start-Sleep -Milliseconds 500 }
Note ("final: " + (($final | Group-Object Cluster, Code | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join "; "))

$log.Add("")
$log.Add("SUMMARY")
$log.Add("  time to first response from surviving cluster (RTO): ${firstOther}s")
$log.Add("  failed probes during the failover window: $errors")
$log.Add("  time for restored cluster to serve traffic again:  ${back}s after scale-up (pods ready in ${podsReady}s)")
$log | Out-File $OutFile -Encoding utf8
Write-Host "Saved to $OutFile"
