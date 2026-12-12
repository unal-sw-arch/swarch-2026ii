param(
    [string]$RunId = ([DateTime]::UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'"))
)

$ErrorActionPreference = 'Stop'
if ($RunId -notmatch '^[A-Za-z0-9_-]+$') { throw 'RunId may contain only letters, numbers, underscores, and hyphens.' }
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$evidence = Join-Path $PSScriptRoot 'evidence\load-balancer'
$compose = @('compose', '-f', 'docker-compose.yml', '-f', 'docs/performance/docker-compose.load-balancer.yml')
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

function Invoke-Docker {
    param([string[]]$Arguments)
    $previousPreference = $ErrorActionPreference
    try {
        # Windows PowerShell 5.1 can promote Docker stderr output to ErrorRecord.
        $ErrorActionPreference = 'Continue'
        $lines = & docker @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $previousPreference }
    if ($exitCode -ne 0) { throw "docker $($Arguments -join ' ') failed: $($lines -join ' ')" }
    return ($lines -join "`n").Trim()
}

function Wait-ContainerState {
    param([string]$Container, [string]$ExpectedState, [int]$TimeoutSeconds = 180)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $state = Invoke-Docker @('inspect', '--format', '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}', $Container)
        if ($state -eq $ExpectedState) { return }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    throw "$Container did not reach state '$ExpectedState' within $TimeoutSeconds seconds. Last state: $state"
}

function Invoke-GatewayEventsProbe {
    $source = @'
import json
import urllib.error
import urllib.request

try:
    response = urllib.request.urlopen("http://127.0.0.1:8000/events/", timeout=4)
    status = response.status
    body = response.read(4096).decode("utf-8", "replace")
    content_type = response.headers.get("content-type", "")
except urllib.error.HTTPError as error:
    status = error.code
    body = error.read(4096).decode("utf-8", "replace")
    content_type = error.headers.get("content-type", "")

try:
    payload = json.loads(body)
    events = payload if isinstance(payload, list) else payload.get("results", [])
    has_published_event = isinstance(events, list) and any(
        isinstance(event, dict) and event.get("published") is True for event in events
    )
    valid_json = True
except (TypeError, ValueError):
    has_published_event = False
    valid_json = False

print(json.dumps({
    "status": status,
    "content_type": content_type,
    "valid_json": valid_json,
    "has_published_event": has_published_event,
    "body_prefix": body[:200],
}))
'@
    $byteValues = [string]::Join(',', [System.Text.Encoding]::UTF8.GetBytes($source))
    $probe = "exec(bytes([$byteValues]))"
    $output = Invoke-Docker @('exec', 'undesparche_gateway', 'python', '-c', $probe)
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
        if ($lastProbe.status -eq $ExpectedStatus -and $isJson -and $contentMatches) { return $lastProbe }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    throw "Gateway did not return HTTP $ExpectedStatus with the expected JSON body. Last probe: $($lastProbe | ConvertTo-Json -Compress)"
}

function Wait-DefaultStackHealthy {
    $healthy = @(
        'undesparche_events_1',
        'undesparche_events_2',
        'undesparche_events_lb',
        'undesparche_gateway',
        'undesparche_users_service',
        'undesparche_inventory_service'
    )
    foreach ($container in $healthy) { Wait-ContainerState -Container $container -ExpectedState 'healthy' -TimeoutSeconds 300 }
    $worker = Invoke-Docker @('inspect', '--format', '{{.State.Status}}', 'undesparche_events_worker')
    if ($worker -ne 'running') { throw "events-worker is not running after restoration: $worker" }
}

New-Item -ItemType Directory -Force -Path $evidence | Out-Null
Push-Location $repoRoot
try {
    try {
        Invoke-Docker ($compose + @('stop', 'events', 'events-replica')) | Out-Null
        # Compose waits for HAProxy to start, not for its health, preserving the documented degraded mode.
        Invoke-Docker ($compose + @('up', '-d', 'events-lb', 'gateway')) | Out-Null
        Wait-ContainerState -Container 'undesparche_gateway' -ExpectedState 'healthy' -TimeoutSeconds 180
        Wait-ContainerState -Container 'undesparche_events_lb' -ExpectedState 'unhealthy' -TimeoutSeconds 180
        $result.gateway_healthy_without_events = $true
        $result.haproxy_unhealthy_without_events = $true

        $result.without_events_probe = Wait-GatewayProbe -ExpectedStatus 503

        Invoke-Docker ($compose + @('start', 'events')) | Out-Null
        Wait-ContainerState -Container 'undesparche_events_1' -ExpectedState 'healthy' -TimeoutSeconds 180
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
