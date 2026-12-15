# Shared by the availability checks. Resolve IDs in the selected Compose project.
$compose = @('compose')
foreach ($file in $ComposeFiles) { $compose += @('-f', $file) }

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

function Get-ServiceState {
    param([string]$Service, [string]$Format = '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}')
    $id = Invoke-Docker ($compose + @('ps', '--all', '--quiet', $Service))
    if ($id -notmatch '^[a-f0-9]{12,64}$') { throw "Expected one container for $Service" }
    return Invoke-Docker @('inspect', '--format', $Format, $id)
}

function Get-StartupIdentity {
    $identity = @{}
    foreach ($service in 'gateway', 'events-lb') {
        $identity[$service] = Get-ServiceState $service '{{.Id}} {{.State.StartedAt}}'
    }
    return $identity
}

function Get-MonitorStatus {
    $code = "import httpx; print(httpx.get('https://events-lb:8080/healthz', verify='/certs/ca.crt', cert=('/certs/gateway-client.crt','/certs/gateway-client.key'), timeout=3).status_code)"
    return Invoke-Docker ($compose + @('exec', '-T', 'gateway', 'python', '-c', $code))
}
