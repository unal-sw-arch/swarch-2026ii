param(
    [string]$RunId = ([DateTime]::UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'")),
    [string[]]$ComposeFiles = @('docker-compose.yml')
)

$ErrorActionPreference = 'Stop'
if ($RunId -notmatch '^[A-Za-z0-9_-]+$') { throw 'RunId may contain only letters, numbers, underscores, and hyphens.' }
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$evidence = Join-Path $PSScriptRoot 'evidence\load-balancer'
. (Join-Path $PSScriptRoot 'load-balancer-probes.ps1')
$result = [ordered]@{
    run_id = $RunId
    started_at_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    events_1_only_response = $null
    events_2_only_response = $null
    both_instances_down_response = $null
    recovery_responses = @()
    events_2_seen_after_recovery = $false
    both_backends_seen_after_recovery = $false
    haproxy_restart_count_before = $null
    haproxy_restart_count_after = $null
    failure = $null
    recovery_failure = $null
}

function Wait-Healthy {
    param([string[]]$Containers, [int]$TimeoutSeconds = 180)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $ready = $true
        foreach ($container in $Containers) {
            $state = Get-ServiceState $container
            if ($state -ne 'healthy') { $ready = $false; break }
        }
        if ($ready) { return }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    throw "Containers did not become healthy in time: $($Containers -join ', ')"
}

function Invoke-GatewayEventsGet {
    param([string]$RequestId = ([guid]::NewGuid().ToString()))
    $source = @'
import json
import urllib.error
import urllib.request

try:
    response = urllib.request.urlopen("http://127.0.0.1:8000/events/?_lb_request_id=__REQUEST_ID__", timeout=3)
    status = response.status
    body = response.read().decode("utf-8", "replace")
    content_type = response.headers.get("content-type", "")
except urllib.error.HTTPError as error:
    status = error.code
    body = error.read().decode("utf-8", "replace")
    content_type = error.headers.get("content-type", "")

try:
    payload = json.loads(body)
    valid_body = (isinstance(payload, list) if status == 200
                  else isinstance(payload, dict) and bool(payload.get("detail")))
except ValueError:
    valid_body = False
print(json.dumps({"request_id": "__REQUEST_ID__", "status": status, "content_type": content_type,
                  "body_prefix": body[:200], "valid_body": valid_body}))
'@
    $source = $source.Replace('__REQUEST_ID__', $RequestId)
    $byteValues = [string]::Join(',', [System.Text.Encoding]::UTF8.GetBytes($source))
    $probe = "exec(bytes([$byteValues]))"
    $output = Invoke-Docker ($compose + @('exec', '-T', 'gateway', 'python', '-c', $probe))
    return ($output | ConvertFrom-Json)
}

function Get-HaproxyProbeRoute {
    param([string]$RequestId)
    $logs = Invoke-Docker ($compose + @('logs', '--no-color', '--timestamps', '--since', '3m', 'events-lb'))
    $escapedId = [regex]::Escape($RequestId)
    $line = ($logs -split "`n" | Where-Object { $_ -match "GET /events/\?_lb_request_id=$escapedId HTTP/1\.1" } | Select-Object -Last 1)
    if (-not $line) { return $null }
    if ($line -match 'events_backend/(events-1|events-2)') { return $Matches[1] }
    if ($line -match 'events_frontend/<NOSRV>\s+\S+\s+503\s') { return 'no-backend' }
    return $null
}

function Wait-ForProbe {
    param(
        [int]$ExpectedStatus,
        [string]$ExpectedBackend,
        [string]$ExpectedBodyFragment,
        [int]$TimeoutSeconds = 45,
        [switch]$RequireBackendRoute,
        [switch]$SingleAttempt
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $lastProbe = $null
    $lastBackend = $null
    do {
        $lastProbe = Invoke-GatewayEventsGet
        $lastBackend = Get-HaproxyProbeRoute $lastProbe.request_id
        $statusMatches = $lastProbe.status -eq $ExpectedStatus
        $backendMatches = if ($ExpectedBackend) { $lastBackend -eq $ExpectedBackend }
            elseif ($RequireBackendRoute) { $lastBackend -in @('events-1', 'events-2') }
            else { $true }
        $bodyMatches = -not $ExpectedBodyFragment -or $lastProbe.body_prefix -match [regex]::Escape($ExpectedBodyFragment)
        $isJson = $lastProbe.content_type -match 'application/json'
        $jsonBodyValid = $lastProbe.valid_body -and ($ExpectedStatus -ne 503 -or (Get-MonitorStatus) -eq 503)
        if ($statusMatches -and $backendMatches -and $bodyMatches -and $isJson -and $jsonBodyValid) {
            return [pscustomobject]@{ probe = $lastProbe; backend = $lastBackend }
        }
        if ($SingleAttempt) { throw "Recovery request $($lastProbe.request_id) failed: status=$($lastProbe.status) backend=$lastBackend" }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    throw "Probe condition timed out: expected HTTP $ExpectedStatus backend='$ExpectedBackend'; last status=$($lastProbe.status), backend='$lastBackend', content-type='$($lastProbe.content_type)', body='$($lastProbe.body_prefix)'."
}

New-Item -ItemType Directory -Force -Path $evidence | Out-Null
Push-Location $repoRoot
try {
    try {
        Wait-Healthy @('events', 'events-replica', 'events-lb', 'gateway')
        $result.haproxy_restart_count_before = [int](Get-ServiceState 'events-lb' '{{.RestartCount}}')
        $result.haproxy_process_before = Get-ServiceState 'events-lb' '{{.Id}} {{.State.StartedAt}}'

        Invoke-Docker ($compose + @('stop', 'events-replica')) | Out-Null
        $probe = Wait-ForProbe -ExpectedStatus 200 -ExpectedBackend 'events-1' -ExpectedBodyFragment '['
        $result.events_1_only_response = $probe

        Invoke-Docker ($compose + @('start', 'events-replica')) | Out-Null
        Wait-Healthy @('events-replica')
        Invoke-Docker ($compose + @('stop', 'events')) | Out-Null
        $probe = Wait-ForProbe -ExpectedStatus 200 -ExpectedBackend 'events-2' -ExpectedBodyFragment '['
        $result.events_2_only_response = $probe

        Invoke-Docker ($compose + @('stop', 'events-replica')) | Out-Null
        $probe = Wait-ForProbe -ExpectedStatus 503 -ExpectedBackend no-backend
        $result.both_instances_down_response = $probe.probe
        $result.down_route = $probe.backend
        $result.monitor_status = 503
    }
    catch {
        $result.failure = $_.Exception.Message
    }
    finally {
        try {
            Invoke-Docker ($compose + @('start', 'events', 'events-replica')) | Out-Null
            Wait-Healthy @('events', 'events-replica', 'events-lb', 'gateway')
            for ($index = 0; $index -lt 8; $index++) {
                $probe = Wait-ForProbe -ExpectedStatus 200 -ExpectedBodyFragment '[' -SingleAttempt -RequireBackendRoute
                $result.recovery_responses += [pscustomobject]@{ status = $probe.probe.status; backend = $probe.backend; request_id = $probe.probe.request_id }
            }
            $recoveryBackends = @($result.recovery_responses | ForEach-Object { $_.backend } | Select-Object -Unique)
            $result.events_2_seen_after_recovery = $recoveryBackends -contains 'events-2'
            $result.both_backends_seen_after_recovery = ($recoveryBackends -contains 'events-1') -and $result.events_2_seen_after_recovery
            if (-not $result.both_backends_seen_after_recovery) {
                throw "Recovery probes did not reach both backends: $($recoveryBackends -join ', ')"
            }
            $result.haproxy_restart_count_after = [int](Get-ServiceState 'events-lb' '{{.RestartCount}}')
            $result.haproxy_process_after = Get-ServiceState 'events-lb' '{{.Id}} {{.State.StartedAt}}'
            if ($result.haproxy_process_after -ne $result.haproxy_process_before -or $result.haproxy_restart_count_after -ne $result.haproxy_restart_count_before) { throw 'HAProxy restarted during the failover scenario.' }
        }
        catch {
            $result.recovery_failure = $_.Exception.Message
        }
    }
}
finally {
    $result.completed_at_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    $result | ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $evidence "$RunId-failover.json") -Encoding utf8
    Pop-Location
}

if ($result.failure -or $result.recovery_failure) {
    throw "Failover verification failed; see evidence/load-balancer/$RunId-failover.json"
}
$result | ConvertTo-Json -Depth 6
