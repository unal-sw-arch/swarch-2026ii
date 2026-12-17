# =============================================================================
# Laboratorio 5 — levantamiento del stack por fase
#
#   before : compose base (una instancia de order-service, sin balanceador)
#   after  : compose base + overlay (HAProxy + 3 réplicas de order-service)
#   down   : baja todo (incluye overlay y volúmenes si -Fresh)
#   reset  : down -v + up (datos limpios, misma condición inicial)
#
# El MISMO .env.lab5 se usa en before y after para que los límites de tasa del
# gateway no cambien entre fases.
#
# Ejemplos:
#   .\stack.ps1 -Phase after -Fresh -Wait
#   .\stack.ps1 -Phase before
#   .\stack.ps1 -Phase down -Fresh
# =============================================================================
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('before', 'after', 'down', 'reset')]
    [string]$Phase,

    [switch]$Fresh,   # baja volúmenes antes de levantar / al bajar
    [switch]$NoBuild,
    [switch]$Wait,
    [int]$TimeoutSeconds = 300
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

$envFile = Join-Path $root '.env.lab5'
if (-not (Test-Path $envFile)) {
    Copy-Item (Join-Path $root '.env.lab5.example') $envFile
    Write-Host "Creado .env.lab5 desde .env.lab5.example (revísalo antes de medir)." -ForegroundColor Yellow
}

function Compose([string[]]$extra, [switch]$WithOverlay) {
    $composeArgs = @('compose', '-f', 'docker-compose.p2.yml')
    if ($WithOverlay) { $composeArgs += @('-f', 'docker-compose.lab5.yml') }
    $composeArgs += @('--env-file', '.env.lab5') + $extra
    & docker @composeArgs
    if ($LASTEXITCODE -ne 0) { throw "docker compose falló (exit $LASTEXITCODE)" }
}

function Down([switch]$Volumes) {
    $extra = @('down', '--remove-orphans')
    if ($Volumes) { $extra += '-v' }
    Compose -extra $extra -WithOverlay
}

switch ($Phase) {
    'down' {
        Down -Volumes:$Fresh
    }
    'reset' {
        Down -Volumes
        $up = @('up', '-d', '--remove-orphans')
        if (-not $NoBuild) { $up += '--build' }
        Compose -extra $up
    }
    'before' {
        if ($Fresh) { Down -Volumes }
        $up = @('up', '-d', '--remove-orphans')
        if (-not $NoBuild) { $up += '--build' }
        Compose -extra $up
    }
    'after' {
        if ($Fresh) { Down -Volumes }
        $up = @('up', '-d', '--remove-orphans')
        if (-not $NoBuild) { $up += '--build' }
        Compose -extra $up -WithOverlay
    }
}

if ($Wait -and $Phase -ne 'down') {
    Write-Host "Esperando el API Gateway en http://localhost:8080/health ..." -ForegroundColor Cyan
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $response = Invoke-WebRequest -UseBasicParsing -Uri 'http://localhost:8080/health' -TimeoutSec 3
            if ($response.StatusCode -eq 200) {
                Write-Host "API Gateway listo." -ForegroundColor Green
                break
            }
        } catch {
            Start-Sleep -Seconds 5
        }
    }
    if ((Get-Date) -ge $deadline) { throw "Timeout esperando el API Gateway." }
}

Write-Host ""
Write-Host "Servicios del proyecto:" -ForegroundColor Cyan
docker compose -f docker-compose.p2.yml -f docker-compose.lab5.yml --env-file .env.lab5 ps --format 'table {{.Name}}\t{{.Status}}'
exit 0
