# =============================================================================
# Laboratorio 5 — orquestador de la matriz completa
#
# Ejecuta, para cada fase (before/after):
#   1. stack limpio (volúmenes nuevos)
#   2. smoke test funcional
#   3. usuarios de carga (500 por defecto)
#   4. calentamiento
#   5. niveles 1, 50, 200 y 500 con 3 repeticiones
#   6. evidencia: compose ps, docker stats, HAProxy stats y manifiesto
#
# Al final genera las gráficas. Deja el log en results/lab5-run.log y la
# evidencia en docs/lab5-performance/evidence/.
#
# Uso:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/run-all.ps1
# =============================================================================
[CmdletBinding()]
param(
    [int]$Users = 500,
    [int]$Repeats = 3,
    [string]$Levels = '1,50,200,500',
    [int]$SteadySeconds = 120,
    [string]$Jmeter = 'jmeter',
    [string]$Python = 'python',
    [ValidateSet('before', 'after')]
    [string[]]$Phases = @('before', 'after'),
    [switch]$KeepSummary
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

$results = Join-Path $root 'results'
$evidence = Join-Path $root 'docs/lab5-performance/evidence'
New-Item -ItemType Directory -Path $results, $evidence -Force | Out-Null

$log = Join-Path $results 'lab5-run.log'
try { Start-Transcript -Path $log -Append | Out-Null } catch { }

if (-not (Get-Command $Jmeter -ErrorAction SilentlyContinue)) {
    $fallback = 'C:\tools\apache-jmeter-5.6.3\bin\jmeter.bat'
    if (Test-Path $fallback) {
        $Jmeter = $fallback
    } else {
        throw "No se encontró JMeter. Instálalo o pasa -Jmeter <ruta>."
    }
}

if (-not (Get-Command $Python -ErrorAction SilentlyContinue)) {
    $Python = 'py'
}

# Mismo parseo defensivo que run.ps1: evita que "1,50,200,500" termine como
# un único nivel de 150200500 usuarios.
$MaxThreads = 1000
$levelList = @(
    $Levels -split '[,\s]+' |
        Where-Object { $_ -ne '' } |
        ForEach-Object {
            $parsed = 0
            if (-not [int]::TryParse($_, [ref]$parsed)) {
                throw "Nivel inválido: '$_'. Usa '-Levels 1,50,200,500'."
            }
            $parsed
        } |
        Sort-Object -Unique
)
if ($levelList.Count -eq 0) { throw "No hay niveles para ejecutar." }
foreach ($level in $levelList) {
    if ($level -lt 1 -or $level -gt $MaxThreads) {
        throw "Nivel fuera de rango: $level (máximo $MaxThreads)."
    }
}
Write-Host ("Niveles: {0}" -f ($levelList -join ', ')) -ForegroundColor DarkGray

$stack = Join-Path $root 'tests/performance/stack.ps1'
$run = Join-Path $root 'tests/performance/run.ps1'
$smoke = Join-Path $root 'tests/performance/smoke.ps1'
$setup = Join-Path $root 'tests/performance/setup-data.py'
$charts = Join-Path $root 'tests/performance/charts.py'
$sampler = Join-Path $root 'tests/performance/sample-stats.ps1'
$usersCsv = Join-Path $root 'tests/performance/data/users-bulk.csv'

if (-not $KeepSummary) {
    Remove-Item (Join-Path $results 'summary.csv') -Force -ErrorAction SilentlyContinue
}

function Save-Environment {
    $out = Join-Path $evidence 'environment.txt'
    $lines = @(
        "Fecha: $(Get-Date -Format o)"
        "Rama: $(& git rev-parse --abbrev-ref HEAD)"
        "Commit: $(& git rev-parse HEAD)"
        "Docker Engine: $(& docker version --format '{{.Server.Version}}' 2>$null)"
        "Docker Compose: $(& docker compose version 2>$null)"
        "JMeter: $([regex]::Match(((& $Jmeter -v 2>&1) -join ' '), '\d+\.\d+\.\d+').Value) ($Jmeter)"
        "Python: $(& $Python --version 2>&1)"
        "Host: $($env:COMPUTERNAME)"
        "SO: $((Get-CimInstance Win32_OperatingSystem).Caption)"
        "CPU lógicos: $((Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors)"
        "RAM total: $((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory) bytes"
        "Docker CPUs: $(& docker info --format '{{.NCPU}}' 2>$null)"
        "Docker RAM: $(& docker info --format '{{.MemTotal}}' 2>$null) bytes"
    )
    $lines | Set-Content -Path $out -Encoding utf8
    Write-Host "Entorno guardado en $out" -ForegroundColor DarkGray
}

function Save-ComposePs([string]$Phase, [string]$OutFile) {
    $composeArgs = @('compose', '-f', 'docker-compose.p2.yml')
    if ($Phase -eq 'after') {
        $composeArgs += @('-f', 'docker-compose.lab5.yml')
    }
    $composeArgs += @('--env-file', '.env.lab5', 'ps', '--format', 'table {{.Name}}\t{{.Status}}')
    & docker @composeArgs 2>&1 | Out-File -FilePath $OutFile -Encoding utf8
}

function Save-DockerStats([string]$Phase, [string]$Suffix) {
    $out = Join-Path $evidence "docker-stats-$Phase-$Suffix.csv"
    & docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}\t{{.BlockIO}}' 2>&1 |
        Out-File -FilePath $out -Encoding utf8
}

function Save-HaproxyStats([string]$Phase, [string]$Suffix) {
    if ($Phase -ne 'after') { return }
    try {
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 10 `
            -Uri 'http://localhost:8404/;csv' `
            -OutFile (Join-Path $evidence "haproxy-stats-$Phase-$Suffix.csv")
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 10 `
            -Uri 'http://localhost:8404/' `
            -OutFile (Join-Path $evidence "haproxy-stats-$Phase-$Suffix.html")
    } catch {
        Write-Warning "No se pudo guardar HAProxy stats ($Suffix): $($_.Exception.Message)"
    }
}

Save-Environment

foreach ($phase in $Phases) {
    Write-Host ""
    Write-Host "################ FASE $phase ################" -ForegroundColor Magenta

    & powershell -NoProfile -ExecutionPolicy Bypass -File $stack -Phase $phase -Fresh -Wait
    if ($LASTEXITCODE -ne 0) { throw "stack.ps1 falló en la fase $phase." }
    Start-Sleep -Seconds 5

    Save-ComposePs $phase (Join-Path $evidence "compose-ps-$phase.txt")
    Save-DockerStats $phase 'idle'
    Save-HaproxyStats $phase 'idle'

    Write-Host "Smoke funcional ($phase)..." -ForegroundColor Cyan
    $smokeOk = $false
    for ($attempt = 1; $attempt -le 12; $attempt++) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $smoke
        if ($LASTEXITCODE -eq 0) {
            $smokeOk = $true
            break
        }
        Write-Warning "Smoke intento $attempt falló; reintentando en 10 s..."
        Start-Sleep -Seconds 10
    }
    if (-not $smokeOk) { throw "smoke.ps1 falló en la fase $phase." }

    Write-Host "Creando $Users usuarios de carga ($phase)..." -ForegroundColor Cyan
    $setupOk = $false
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        & $Python $setup --users $Users --out $usersCsv
        if ($LASTEXITCODE -eq 0) {
            $setupOk = $true
            break
        }
        Write-Warning "setup-data.py intento $attempt falló; reintentando en 5 s..."
        Start-Sleep -Seconds 5
    }
    if (-not $setupOk) { throw "setup-data.py falló en la fase $phase." }

    Write-Host "Calentamiento ($phase)..." -ForegroundColor Cyan
    & powershell -NoProfile -ExecutionPolicy Bypass -File $run `
        -Phase $phase -Warmup -WarmupOnly -UsersCsv $usersCsv `
        -Jmeter $Jmeter -Python $Python
    if ($LASTEXITCODE -ne 0) { throw "El calentamiento falló en la fase $phase." }

    foreach ($level in $levelList) {
        Write-Host ""
        Write-Host "---- $phase | $level usuarios ----" -ForegroundColor Cyan

        $statsOut = Join-Path $evidence "stats-$phase-$level.csv"
        Remove-Item $statsOut, "$statsOut.stop" -Force -ErrorAction SilentlyContinue
        $statsProc = Start-Process -FilePath 'powershell' `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $sampler, '-Out', $statsOut, '-IntervalSeconds', '10') `
            -PassThru -WindowStyle Hidden

        try {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $run `
                -Phase $phase -Levels $level -Repeats $Repeats -SteadySeconds $SteadySeconds `
                -UsersCsv $usersCsv -Force -Jmeter $Jmeter -Python $Python
            if ($LASTEXITCODE -ne 0) { throw "run.ps1 falló en $phase/$level." }
        } finally {
            New-Item -ItemType File -Path "$statsOut.stop" -Force | Out-Null
            if ($statsProc) {
                $statsProc.WaitForExit(30000) | Out-Null
                if (-not $statsProc.HasExited) { $statsProc.Kill() }
            }
            Remove-Item "$statsOut.stop" -Force -ErrorAction SilentlyContinue
        }

        Save-DockerStats $phase "after-$level"
        Save-ComposePs $phase (Join-Path $evidence "compose-ps-$phase-$level.txt")
        Save-HaproxyStats $phase "after-$level"
    }
}

Write-Host ""
Write-Host "Generando gráficas..." -ForegroundColor Cyan
& $Python $charts --summary (Join-Path $results 'summary.csv') --outdir $results --auto-knee
if ($LASTEXITCODE -ne 0) { throw "charts.py falló." }

Write-Host ""
Write-Host "Matriz completa. Revisa results/summary.csv, results/*.png y docs/lab5-performance/evidence/." -ForegroundColor Green

try { Stop-Transcript | Out-Null } catch { }
exit 0
