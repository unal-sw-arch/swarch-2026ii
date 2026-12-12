param(
    [string]$RunId = ([DateTime]::UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'"))
)

$ErrorActionPreference = 'Stop'
if ($RunId -notmatch '^[A-Za-z0-9_-]+$') { throw 'RunId may contain only letters, numbers, underscores, and hyphens.' }
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$evidence = Join-Path $PSScriptRoot 'evidence\load-balancer'
$gatewayContainer = 'undesparche_gateway'
$compose = @('compose', '-f', 'docker-compose.yml')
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

function Invoke-Docker {
    param([string[]]$Arguments)
    $previousPreference = $ErrorActionPreference
    try {
        # Windows PowerShell 5.1 can promote Docker stderr output to ErrorRecord.
        $ErrorActionPreference = 'Continue'
        $lines = & docker @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    if ($exitCode -ne 0) { throw "docker $($Arguments -join ' ') failed: $($lines -join ' ')" }
    return ($lines -join "`n").Trim()
}

function Wait-Healthy {
    param([string[]]$Containers, [int]$TimeoutSeconds = 180)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $ready = $true
        foreach ($container in $Containers) {
            $state = Invoke-Docker @('inspect', '--format', '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}', $container)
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
    body = response.read(200).decode("utf-8", "replace")
    content_type = response.headers.get("content-type", "")
except urllib.error.HTTPError as error:
    status = error.code
    body = error.read(200).decode("utf-8", "replace")
    content_type = error.headers.get("content-type", "")

print(json.dumps({"request_id": "__REQUEST_ID__", "status": status, "content_type": content_type, "body_prefix": body}))
'@
    $source = $source.Replace('__REQUEST_ID__', $RequestId)
    $byteValues = [string]::Join(',', [System.Text.Encoding]::UTF8.GetBytes($source))
    $probe = "exec(bytes([$byteValues]))"
    $output = Invoke-Docker @('exec', $gatewayContainer, 'python', '-c', $probe)
    return ($output | ConvertFrom-Json)
}

function Get-HaproxyProbeRoute {
    param([string]$RequestId)
    $logs = Invoke-Docker ($compose + @('logs', '--no-color', '--timestamps', '--since', '3m', 'events-lb'))
    $escapedId = [regex]::Escape($RequestId)
    $line = ($logs -split "`n" | Where-Object { $_ -match "GET /events/\?_lb_request_id=$escapedId HTTP/1\.1" } | Select-Object -Last 1)
    if (-not $line) { return $null }
    if ($line -match 'events_backend/(events-1|events-2)') { return $Matches[1] }
    return 'no-backend'
}

function Wait-ForProbe {
    param(
        [int]$ExpectedStatus,
        [string]$ExpectedBackend,
        [string]$ExpectedBodyFragment,
        [int]$TimeoutSeconds = 45,
        [switch]$RequireBackendRoute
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
        $jsonBodyValid = $true
        if ($ExpectedStatus -eq 503) {
            try {
                $parsedErrorBody = $lastProbe.body_prefix | ConvertFrom-Json -ErrorAction Stop
                $jsonBodyValid = $null -ne $parsedErrorBody
            }
            catch { $jsonBodyValid = $false }
        }
        if ($statusMatches -and $backendMatches -and $bodyMatches -and $isJson -and $jsonBodyValid) {
            return [pscustomobject]@{ probe = $lastProbe; backend = $lastBackend }
        }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    throw "Probe condition timed out: expected HTTP $ExpectedStatus backend='$ExpectedBackend'; last status=$($lastProbe.status), backend='$lastBackend', content-type='$($lastProbe.content_type)', body='$($lastProbe.body_prefix)'."
}

New-Item -ItemType Directory -Force -Path $evidence | Out-Null
Push-Location $repoRoot
try {
    try {
        Wait-Healthy @('undesparche_events_1', 'undesparche_events_2', 'undesparche_events_lb', $gatewayContainer)
        $result.haproxy_restart_count_before = [int](Invoke-Docker @('inspect', '--format', '{{.RestartCount}}', 'undesparche_events_lb'))

        Invoke-Docker ($compose + @('stop', 'events-replica')) | Out-Null
        $probe = Wait-ForProbe -ExpectedStatus 200 -ExpectedBackend 'events-1' -ExpectedBodyFragment '['
        $result.events_1_only_response = $probe

        Invoke-Docker ($compose + @('start', 'events-replica')) | Out-Null
        Wait-Healthy @('undesparche_events_2')
        Invoke-Docker ($compose + @('stop', 'events')) | Out-Null
        $probe = Wait-ForProbe -ExpectedStatus 200 -ExpectedBackend 'events-2' -ExpectedBodyFragment '['
        $result.events_2_only_response = $probe

        Invoke-Docker ($compose + @('stop', 'events-replica')) | Out-Null
        $probe = Wait-ForProbe -ExpectedStatus 503
        $result.both_instances_down_response = $probe.probe
    }
    catch {
        $result.failure = $_.Exception.Message
    }
    finally {
        try {
            Invoke-Docker ($compose + @('start', 'events', 'events-replica')) | Out-Null
            Wait-Healthy @('undesparche_events_1', 'undesparche_events_2', 'undesparche_events_lb', $gatewayContainer)
            for ($index = 0; $index -lt 8; $index++) {
                $probe = Wait-ForProbe -ExpectedStatus 200 -ExpectedBodyFragment '[' -TimeoutSeconds 20 -RequireBackendRoute
                $result.recovery_responses += [pscustomobject]@{ status = $probe.probe.status; backend = $probe.backend; request_id = $probe.probe.request_id }
            }
            $recoveryBackends = @($result.recovery_responses | ForEach-Object { $_.backend } | Select-Object -Unique)
            $result.events_2_seen_after_recovery = $recoveryBackends -contains 'events-2'
            $result.both_backends_seen_after_recovery = ($recoveryBackends -contains 'events-1') -and $result.events_2_seen_after_recovery
            if (-not $result.both_backends_seen_after_recovery) {
                throw "Recovery probes did not reach both backends: $($recoveryBackends -join ', ')"
            }
            $result.haproxy_restart_count_after = [int](Invoke-Docker @('inspect', '--format', '{{.RestartCount}}', 'undesparche_events_lb'))
            if ($result.haproxy_restart_count_after -ne $result.haproxy_restart_count_before) { throw 'HAProxy restarted during the failover scenario.' }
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
