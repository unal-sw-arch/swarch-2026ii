param(
    [string]$RunId = ([DateTime]::UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'"))
)

$ErrorActionPreference = 'Stop'
if ($RunId -notmatch '^[A-Za-z0-9_-]+$') { throw 'RunId may contain only letters, numbers, underscores, and hyphens.' }
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$evidence = Join-Path $PSScriptRoot 'evidence\load-balancer'
$network = "undesparche_lb_timeout_$RunId"
$mockContainer = "lb_timeout_mock_$RunId"
$proxyContainer = "lb_timeout_proxy_$RunId"
$configPath = Join-Path $evidence "$RunId-timeout-check.cfg"
$logPath = Join-Path $evidence "$RunId-timeout-check-haproxy.log"
$resultPath = Join-Path $evidence "$RunId-timeout-check.json"
$result = [ordered]@{
    run_id = $RunId
    started_at_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    image = $null
    timeout_connect = '2s'
    timeout_check = '1s'
    connect_check_status = $null
    connect_check_duration_ms = $null
    slow_http_status = $null
    slow_http_detected_down_ms = $null
    restored_http_status = $null
    failure_stage = $null
    failure = $null
}
$networkCreated = $false
$mockCreated = $false
$proxyCreated = $false
$stage = 'initialize'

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

function Invoke-PythonInContainer {
    param([string]$Container, [string]$Source)
    $byteValues = [string]::Join(',', [System.Text.Encoding]::UTF8.GetBytes($Source))
    $expression = "exec(bytes([$byteValues]))"
    return Invoke-Docker @('exec', $Container, 'python', '-c', $expression)
}

function Invoke-HealthStatusProbe {
    param([int]$Port)
    $source = @"
import json
import urllib.error
import urllib.request
try:
    response = urllib.request.urlopen('http://$($proxyContainer):$Port/healthz', timeout=2)
    status = response.status
except urllib.error.HTTPError as error:
    status = error.code
print(json.dumps({'status': status}))
"@
    return (Invoke-PythonInContainer -Container $mockContainer -Source $source | ConvertFrom-Json)
}

function Wait-HealthStatus {
    param([int]$Port, [int]$ExpectedStatus, [int]$TimeoutSeconds = 10)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $last = $null
    do {
        $last = Invoke-HealthStatusProbe -Port $Port
        if ($last.status -eq $ExpectedStatus) { return $last.status }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $deadline)
    throw "HAProxy test frontend $Port did not return HTTP $ExpectedStatus; last status was $($last.status)."
}

function Get-BackendStat {
    param([string]$Backend, [string]$Server)
    $source = @"
import csv, json, urllib.request
text = urllib.request.urlopen('http://$($proxyContainer):18082/stats;csv', timeout=2).read().decode()
rows = list(csv.reader(text.splitlines()))
header_row = next(row for row in rows if row and row[0].startswith('# pxname'))
header_row[0] = header_row[0].lstrip('# ')
headers = header_row
for row in rows:
    if len(row) > 1 and row[0] == '$Backend' and row[1] == '$Server':
        record = dict(zip(headers, row))
        print(json.dumps({key: record.get(key, '') for key in ('check_status', 'check_duration', 'last_chk', 'status')}))
        break
else:
    matches = [row[:4] for row in rows if len(row) > 1 and row[1] == '$Server']
    raise SystemExit('Backend/server row not found in HAProxy stats; matching server rows: ' + repr(matches))
"@
    $rawOutput = Invoke-PythonInContainer -Container $mockContainer -Source $source
    try { return (ConvertFrom-Json -InputObject $rawOutput) }
    catch { throw "Could not parse HAProxy stats response as JSON: $rawOutput; parser error: $($_.Exception.Message)" }
}

function Wait-BackendStat {
    param([string]$Backend, [string]$Server, [int]$TimeoutSeconds = 10)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $last = $null
    do {
        $last = Get-BackendStat -Backend $Backend -Server $Server
        if ($last.check_status -and $last.check_duration -match '^\d+$') { return $last }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $deadline)
    throw "HAProxy did not report a completed check for $Backend/$Server."
}

function Set-MockHealthMode {
    param([ValidateSet('fast', 'slow')][string]$Mode)
    $source = "from pathlib import Path; Path('/tmp/health-mode').write_text('$Mode')"
    Invoke-PythonInContainer -Container $mockContainer -Source $source | Out-Null
}

New-Item -ItemType Directory -Force -Path $evidence | Out-Null
Push-Location $repoRoot
try {
    try {
        $stage = 'check production configuration and image'
        $sourceConfig = Get-Content -Path (Join-Path $repoRoot 'infra/load-balancer/haproxy.cfg') -Raw
        if ($sourceConfig -notmatch '(?m)^\s*timeout\s+connect\s+2s\s*$' -or $sourceConfig -notmatch '(?m)^\s*timeout\s+check\s+1s\s*$') {
            throw 'Production HAProxy configuration must declare timeout connect 2s and timeout check 1s before running this test.'
        }

        $result.image = (& docker inspect --format '{{.Config.Image}}' undesparche_events_1).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Could not identify the Events image for the timeout test.' }
        foreach ($container in @($mockContainer, $proxyContainer)) {
            $existingContainers = Invoke-Docker @('ps', '-a', '--filter', "name=^/$container`$", '--format', '{{.Names}}')
            if ($existingContainers -eq $container) { throw "Refusing to replace existing container $container." }
        }
        $existingNetworks = Invoke-Docker @('network', 'ls', '--filter', "name=^$network`$", '--format', '{{.Name}}')
        if ($existingNetworks -eq $network) { throw "Refusing to replace existing Docker network $network." }
        $stage = 'create isolated network'
        $networkSubnet = $null
        $networkErrors = @()
        foreach ($candidateSubnet in @('10.254.255.0/24', '10.253.255.0/24', '10.252.255.0/24', '172.31.255.0/24')) {
            $previousPreference = $ErrorActionPreference
            try {
                $ErrorActionPreference = 'Continue'
                $networkOutput = & docker network create --internal --subnet $candidateSubnet $network 2>&1
                $networkExit = $LASTEXITCODE
            }
            finally { $ErrorActionPreference = $previousPreference }
            if ($networkExit -eq 0) { $networkSubnet = $candidateSubnet; break }
            $networkErrors += "$candidateSubnet`: $($networkOutput -join ' ')"
        }
        if (-not $networkSubnet) { throw "Could not create a non-overlapping temporary subnet: $($networkErrors -join ' | ')" }
        $networkCreated = $true
        $subnetBase = $networkSubnet.Split('/')[0].Split('.')
        $blackholeIp = "$($subnetBase[0]).$($subnetBase[1]).$($subnetBase[2]).254"

        $stage = 'start delayed health-check backend'
        $mockSource = @'
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import time

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/health/ready/":
            self.send_error(404)
            return
        if Path("/tmp/health-mode").read_text().strip() == "slow":
            time.sleep(3)
        body = b'{"status":"ready"}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass

Path("/tmp/health-mode").write_text("fast")
ThreadingHTTPServer(("0.0.0.0", 8002), Handler).serve_forever()
'@
        $mockBytes = [string]::Join(',', [System.Text.Encoding]::UTF8.GetBytes($mockSource))
        $mockExpression = "exec(bytes([$mockBytes]))"
        Invoke-Docker @('run', '-d', '--name', $mockContainer, '--network', $network, '--network-alias', 'health-mock', '--entrypoint', 'python', $result.image, '-c', $mockExpression) | Out-Null
        $mockCreated = $true

        $stage = 'write isolated HAProxy test config'
        $config = @"
global
    log stdout format raw local0 info
    maxconn 100

defaults
    mode http
    log global
    option httplog
    retries 0
    timeout connect 2s
    timeout check 1s
    timeout client 5s
    timeout server 5s
    timeout queue 2s

frontend response_monitor
    bind :18080
    monitor-uri /healthz
    monitor fail if { nbsrv(response_backend) eq 0 }
    default_backend response_backend

backend response_backend
    balance roundrobin
    option httpchk GET /health/ready/
    http-check expect status 200
    option log-health-checks
    default-server inter 500ms fall 1 rise 1 init-state fully-down
    server delayed-http health-mock:8002 check

backend connection_backend
    option tcp-check
    option log-health-checks
    default-server inter 5s fall 1 rise 1 init-state fully-down
    server connection-stall $blackholeIp`:8002 check

frontend connection_monitor
    bind :18081
    monitor-uri /healthz
    monitor fail if { nbsrv(connection_backend) eq 0 }
    default_backend connection_backend

frontend stats
    bind :18082
    stats enable
    stats uri /stats
    stats refresh 1s
"@
        $config = $config.TrimEnd("`r", "`n") + "`n"
        [System.IO.File]::WriteAllBytes($configPath, [System.Text.Encoding]::UTF8.GetBytes($config))
        $stage = 'start HAProxy timeout probe'
        Invoke-Docker @('run', '-d', '--name', $proxyContainer, '--network', $network, '--network-alias', $proxyContainer, '--mount', "type=bind,source=$configPath,target=/usr/local/etc/haproxy/haproxy.cfg,readonly", 'haproxy:3.2-alpine@sha256:7c37838c41c055e5105217cd118c26274a698c00d4a68c0b26271277f25c6b61') | Out-Null
        $proxyCreated = $true

        $stage = 'measure slow TCP connection check'
        $connectStat = Wait-BackendStat -Backend 'connection_backend' -Server 'connection-stall' -TimeoutSeconds 12
        $result.connect_check_status = $connectStat.check_status
        $result.connect_check_duration_ms = [int]$connectStat.check_duration
        if ($result.connect_check_status -notmatch '^L4' -or $result.connect_check_duration_ms -lt 1000 -or $result.connect_check_duration_ms -gt 2500) {
            throw "The slow TCP check did not honor the expected connection timeout window: $($result.connect_check_status), $($result.connect_check_duration_ms) ms."
        }

        $stage = 'confirm fast HTTP check baseline'
        Wait-HealthStatus -Port 18080 -ExpectedStatus 200 | Out-Null
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $stage = 'measure slow HTTP response check'
        Set-MockHealthMode -Mode 'slow'
        $result.slow_http_status = Wait-HealthStatus -Port 18080 -ExpectedStatus 503 -TimeoutSeconds 5
        $timer.Stop()
        $result.slow_http_detected_down_ms = [int]$timer.ElapsedMilliseconds
        if ($result.slow_http_detected_down_ms -lt 800 -or $result.slow_http_detected_down_ms -gt 2200) {
            throw "Slow HTTP response was not retired within the expected check timeout window: $($result.slow_http_detected_down_ms) ms."
        }

        $stage = 'restore fast HTTP health response'
        Set-MockHealthMode -Mode 'fast'
        $result.restored_http_status = Wait-HealthStatus -Port 18080 -ExpectedStatus 200 -TimeoutSeconds 5
        $result.completed_at_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    }
    catch {
        $result.failure_stage = $stage
        $result.failure = $_.Exception.Message
        $result.failure_type = $_.Exception.GetType().FullName
        if ($_.ScriptStackTrace) { $result.failure_script_stack = $_.ScriptStackTrace }
    }
    finally {
        $cleanupErrors = @()
        if ($proxyCreated) {
            try {
                $proxyLogs = Invoke-Docker @('logs', $proxyContainer)
                $proxyLogs | Out-File -FilePath $logPath -Encoding utf8
            }
            catch { $cleanupErrors += $_.Exception.Message }
            try { Invoke-Docker @('rm', '--force', $proxyContainer) | Out-Null }
            catch { $cleanupErrors += $_.Exception.Message }
        }
        if ($mockCreated) {
            try {
                $mockLogs = Invoke-Docker @('logs', $mockContainer)
                $mockLogs | Out-File -FilePath (Join-Path $evidence "$RunId-timeout-check-mock.log") -Encoding utf8
            }
            catch { $cleanupErrors += $_.Exception.Message }
            try { Invoke-Docker @('rm', '--force', $mockContainer) | Out-Null }
            catch { $cleanupErrors += $_.Exception.Message }
        }
        if ($networkCreated) {
            try { Invoke-Docker @('network', 'rm', $network) | Out-Null }
            catch { $cleanupErrors += $_.Exception.Message }
        }
        if ($cleanupErrors.Count -gt 0 -and -not $result.failure) {
            $result.failure_stage = 'cleanup'
            $result.failure = $cleanupErrors -join ' | '
        }
        $result.completed_at_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        $result | ConvertTo-Json -Depth 6 | Set-Content -Path $resultPath -Encoding utf8
    }
}
finally { Pop-Location }

if ($result.failure) { throw "HAProxy timeout check verification failed; see $RunId-timeout-check.json and $RunId-timeout-check-haproxy.log" }
$result | ConvertTo-Json -Depth 6
