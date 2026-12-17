param(
    [string]$RunId = ([DateTime]::UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'")),
    [string[]]$ComposeFiles = @('docker-compose.yml', 'docs/performance/docker-compose.load-balancer.yml')
)

$ErrorActionPreference = 'Stop'
if ($RunId -notmatch '^[A-Za-z0-9_-]+$') { throw 'RunId may contain only letters, numbers, underscores, and hyphens.' }
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$evidence = Join-Path $PSScriptRoot 'evidence\load-balancer'
. (Join-Path $PSScriptRoot 'load-balancer-probes.ps1')
$result = [ordered]@{
    run_id = $RunId
    started_at_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    gateway_healthy_without_events = $false
    haproxy_unhealthy_without_events = $false
    without_events_probe = $null
    one_instance_probe = $null
    both_instances_restored = $false
    failure = $null
    recovery_failure = $null
}

function Wait-ContainerState {
    param([string]$Container, [string]$ExpectedState, [int]$TimeoutSeconds = 180)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $state = Get-ServiceState $Container
        if ($state -eq $ExpectedState) { return }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    throw "$Container did not reach state '$ExpectedState' within $TimeoutSeconds seconds. Last state: $state"
}

function Invoke-GatewayEventsProbe {
    $requestId = [guid]::NewGuid().ToString()
    $source = @'
import json
import urllib.error
import urllib.request

try:
    response = urllib.request.urlopen("http://127.0.0.1:8000/events/?_lb_request_id=__ID__", timeout=4)
    status = response.status
    body = response.read().decode("utf-8", "replace")
    content_type = response.headers.get("content-type", "")
except urllib.error.HTTPError as error:
    status = error.code
    body = error.read(4096).decode("utf-8", "replace")
    content_type = error.headers.get("content-type", "")

try:
    payload = json.loads(body)
    events = payload if isinstance(payload, list) else payload.get("results", []) if isinstance(payload, dict) else []
    has_published_event = isinstance(events, list) and any(
        isinstance(event, dict) and event.get("published") is True for event in events
    )
    valid_json = status != 503 or (isinstance(payload, dict) and bool(payload.get("detail")))
except (TypeError, ValueError):
    has_published_event = False
    valid_json = False

print(json.dumps({
    "request_id": "__ID__",
    "status": status,
    "content_type": content_type,
    "valid_json": valid_json,
    "has_published_event": has_published_event,
    "body_prefix": body[:200],
}))
'@
    $source = $source.Replace("__ID__", $requestId)
    $byteValues = [string]::Join(',', [System.Text.Encoding]::UTF8.GetBytes($source))
    $probe = "exec(bytes([$byteValues]))"
    $output = Invoke-Docker ($compose + @('exec', '-T', 'gateway', 'python', '-c', $probe))
    return ($output | ConvertFrom-Json)
}

function Wait-GatewayProbe {
    param([int]$ExpectedStatus, [int]$TimeoutSeconds = 90)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $lastProbe = $null
    do {
        $lastProbe = Invoke-GatewayEventsProbe
        $isJson = $lastProbe.content_type -match 'application/json' -and $lastProbe.valid_json
        $contentMatches = if ($ExpectedStatus -eq 200) { $lastProbe.has_published_event } else { $true }
        if ($lastProbe.status -eq $ExpectedStatus -and $isJson -and $contentMatches) {
            if ($ExpectedStatus -ne 503) { return $lastProbe }
            $logs = Invoke-Docker ($compose + @('logs', '--no-color', '--since', '3m', 'events-lb'))
            if ((Get-MonitorStatus) -eq 503 -and $logs -match "events_frontend/<NOSRV>\s+\S+\s+503\s+.*_lb_request_id=$($lastProbe.request_id) ") {
                return $lastProbe
            }
        }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    throw "Gateway did not return HTTP $ExpectedStatus with the expected JSON body. Last probe: $($lastProbe | ConvertTo-Json -Compress)"
}

function Wait-DefaultStackHealthy {
    $healthy = @(
        'events',
        'events-replica',
        'events-lb',
        'gateway',
        'users',
        'inventory'
    )
    foreach ($container in $healthy) { Wait-ContainerState -Container $container -ExpectedState 'healthy' -TimeoutSeconds 300 }
    $worker = Get-ServiceState 'events-worker'
    if ($worker -ne 'running') { throw "events-worker is not running after restoration: $worker" }
}

New-Item -ItemType Directory -Force -Path $evidence | Out-Null
Push-Location $repoRoot
try {
    try {
        Invoke-Docker ($compose + @('stop', 'events', 'events-replica')) | Out-Null
        $result.before = Get-StartupIdentity
        Invoke-Docker ($compose + @('stop', 'gateway', 'events-lb')) | Out-Null
        # Compose waits for HAProxy to start, not for its health, preserving the documented degraded mode.
        Invoke-Docker ($compose + @('up', '-d', 'events-lb', 'gateway')) | Out-Null
        Wait-ContainerState -Container 'gateway' -ExpectedState 'healthy' -TimeoutSeconds 180
        Wait-ContainerState -Container 'events-lb' -ExpectedState 'unhealthy' -TimeoutSeconds 180
        $result.after = Get-StartupIdentity
        foreach ($service in 'gateway', 'events-lb') {
            if ($result.before[$service] -eq $result.after[$service]) { throw "$service did not restart" }
        }
        $result.gateway_healthy_without_events = $true
        $result.haproxy_unhealthy_without_events = $true

        $result.without_events_probe = Wait-GatewayProbe -ExpectedStatus 503

        Invoke-Docker ($compose + @('start', 'events')) | Out-Null
        Wait-ContainerState -Container 'events' -ExpectedState 'healthy' -TimeoutSeconds 180
        $result.one_instance_probe = Wait-GatewayProbe -ExpectedStatus 200 -TimeoutSeconds 120
    }
    catch { $result.failure = $_.Exception.Message }
    finally {
        try {
            Invoke-Docker ($compose + @('up', '-d')) | Out-Null
            Wait-DefaultStackHealthy
            $result.both_instances_restored = $true
        }
        catch { $result.recovery_failure = $_.Exception.Message }
    }
}
finally {
    $result.completed_at_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    $result | ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $evidence "$RunId-degraded-startup.json") -Encoding utf8
    Pop-Location
}

if ($result.failure -or $result.recovery_failure -or -not $result.gateway_healthy_without_events -or -not $result.haproxy_unhealthy_without_events -or -not $result.both_instances_restored) {
    throw "Degraded startup verification failed; see evidence/load-balancer/$RunId-degraded-startup.json"
}
$result | ConvertTo-Json -Depth 6
