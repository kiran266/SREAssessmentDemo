<#
.SYNOPSIS
  Verifies the deployed environment end to end and prints PASS/FAIL per check.
.PARAMETER ProjectId
  GCP project ID.
.PARAMETER GrafanaUrl
  Optional Grafana stack URL; when given, every dashboard panel query is tested too.
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectId,
    [string]$GrafanaUrl = "",
    [string]$Domain = ""
)

$ErrorActionPreference = "Continue"
Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue
$failed = 0

function Check($name, [scriptblock]$test) {
    try { $detail = & $test } catch { $detail = $null }
    if ($detail) { Write-Host ("PASS  {0}  ({1})" -f $name, $detail) -ForegroundColor Green }
    else { Write-Host ("FAIL  {0}" -f $name) -ForegroundColor Red; $script:failed++ }
}

function Get-BqScalar($sql) { ($sql | bq query --project_id=$ProjectId --use_legacy_sql=false --format=csv 2>$null | Select-Object -Skip 1 | Select-Object -First 1) }

# Clusters and workloads
foreach ($c in @(@{ctx = "primary"; name = "gke-primary"}, @{ctx = "secondary"; name = "gke-secondary"})) {
    Check "$($c.name): node Ready" { $n = kubectl --context $c.ctx get nodes --no-headers 2>$null; if ($n -match " Ready ") { "$(@($n).Count) node(s)" } }
    foreach ($app in "app-a", "app-b") {
        Check "$($c.name): $app has >=2 ready replicas" { $r = kubectl --context $c.ctx -n $app get deploy $app -o jsonpath="{.status.readyReplicas}" 2>$null; if ([int]$r -ge 2) { "$r ready" } }
    }
    Check "$($c.name): HPAs present" { $h = kubectl --context $c.ctx get hpa -A --no-headers 2>$null; if (@($h).Count -ge 2) { "$(@($h).Count) HPAs" } }
}

# Public endpoint
$lbIp = gcloud compute addresses describe sre-lb-ip --global --project $ProjectId --format="value(address)" 2>$null
Check "load balancer IP exists" { $lbIp }
foreach ($path in "/", "/a/", "/b/", "/a/call-b") {
    Check "GET http://$lbIp$path returns 200" { $code = curl.exe -s -o NUL -w "%{http_code}" --max-time 10 "http://$lbIp$path"; if ($code -eq "200") { "HTTP $code" } }
}
Check "both clusters are healthy LB backends" {
    $s = gcloud compute backend-services get-health app-a-backend --global --project $ProjectId --format="value(status.healthStatus[].healthState)" 2>$null
    if (@($s | Where-Object { $_ -match "HEALTHY" }).Count -ge 2) { "app-a-backend has healthy endpoints in 2 NEGs" }
}

# Domain (optional): resolves through a public resolver to the load balancer IP, and serves over HTTP by name
if ($Domain) {
    foreach ($fqdn in $Domain, "www.$Domain") {
        Check "DNS: $fqdn resolves to the load balancer IP" { $r = (Resolve-DnsName $fqdn -Type A -Server 8.8.8.8 -DnsOnly -ErrorAction SilentlyContinue | Where-Object { $_.Type -eq "A" }).IPAddress; if ($r -contains $lbIp) { "$fqdn -> $lbIp" } }
    }
    # 200 before the HTTP-to-HTTPS redirect is switched on, 301 after (see decision D10)
    Check "GET http://www.$Domain/a/ returns 200 or 301" { $code = curl.exe -s -o NUL -w "%{http_code}" --max-time 10 "http://www.$Domain/a/"; if ($code -in "200", "301") { "HTTP $code" } }
    foreach ($fqdn in $Domain, "www.$Domain") {
        Check "GET https://$fqdn/a/ returns 200 with a verified certificate" { $r = curl.exe -s -o NUL -w "%{http_code} %{ssl_verify_result}" --max-time 15 "https://$fqdn/a/"; if ($r -eq "200 0") { "HTTPS 200, certificate verified" } }
    }
    Check "certificate for $Domain is valid for more than 14 days" {
        $c = New-Object Net.Sockets.TcpClient($Domain, 443)
        try {
            $ssl = New-Object Net.Security.SslStream($c.GetStream(), $false)
            $ssl.AuthenticateAsClient($Domain)
            $x = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
            $days = [int]($x.NotAfter - (Get-Date)).TotalDays
            if ($days -gt 14) { "$days days left" }
        }
        finally { $c.Close() }
    }
}

# Log export
Check "BigQuery app_logs has rows" { $n = Get-BqScalar "SELECT COUNT(*) FROM ``$ProjectId.app_logs.stdout``"; if ([int]$n -gt 0) { "$n rows" } }
Check "BigQuery lb_logs has rows" { $n = Get-BqScalar "SELECT COUNT(*) FROM ``$ProjectId.lb_logs.requests``"; if ([int]$n -gt 0) { "$n rows" } }
Check "both clusters appear in app logs" { $n = Get-BqScalar "SELECT COUNT(DISTINCT jsonPayload.cluster) FROM ``$ProjectId.app_logs.stdout``"; if ([int]$n -ge 2) { "$n clusters" } }
Check "four BigQuery log sinks and the central bucket sink exist" { $names = @(gcloud logging sinks list --project $ProjectId --format="value(name)" 2>$null); $n = @($names | Where-Object { $_ -like "*-logs-to-bigquery" }).Count; if ($n -eq 4 -and ($names -contains "central-logs-to-bucket")) { "4 BigQuery sinks + central-logs-to-bucket" } }
Check "BigQuery network_logs has firewall rows" { $n = Get-BqScalar "SELECT COUNT(*) FROM ``$ProjectId.network_logs.compute_googleapis_com_firewall``"; if ([int]$n -gt 0) { "$n rows" } }

# Grafana
if ($GrafanaUrl) {
    Write-Host "`nGrafana panel queries:"
    & (Join-Path $PSScriptRoot "test-dashboard.ps1") -GrafanaUrl $GrafanaUrl
}

Write-Host ""
if ($failed -eq 0) { Write-Host "All checks passed." -ForegroundColor Green } else { Write-Host "$failed check(s) failed." -ForegroundColor Red; exit 1 }
