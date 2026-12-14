# =============================================================================
# Laboratorio 5 — ejecución reproducible de JMeter
#
# Ejecuta la matriz de carga contra el stack ya levantado (stack.ps1) y deja:
#   results/<phase>-<users>-r<rep>.jtl         datos crudos
#   results/html/<phase>-<users>-r<rep>/       reporte HTML de JMeter
#   results/summary.csv                        métricas agregadas
#   results/manifest/<phase>-<users>-r<rep>.json  parámetros de cada corrida
#
# La ventana estable se mide con --steady-seconds: summarize.py descarta la
# rampa de subida y usa solo los últimos N segundos de cada corrida.
#
# Ejemplos:
#   # Verificación de 1 usuario (una sola corrida)
#   .\run.ps1 -Phase after -Levels 1 -SteadySeconds 60 -Repeats 1
#
#   # Calentamiento sin medir
#   .\run.ps1 -Phase before -Warmup -WarmupOnly
#
#   # Matriz completa
#   .\run.ps1 -Phase before -UsersCsv tests/performance/data/users-bulk.csv
#   .\run.ps1 -Phase after  -UsersCsv tests/performance/data/users-bulk.csv
# =============================================================================
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('before', 'after')]
    [string]$Phase,

    # Se recibe como texto para que "-Levels 1,50,200,500" funcione también con
    # "powershell -File", donde PowerShell no reconstruye arreglos.
    [string]$Levels = '1,50,200,500',

    [int]$SteadySeconds = 120,
    [int]$Repeats = 3,

    # Máquina del stack (Máquina A). Con dos máquinas, usar la IP de A.
    [string]$TargetHost = 'localhost',
    [int]$Port = 8080,

    [string]$Jmeter = 'jmeter',
    [string]$Python = 'python',
    [string]$UsersCsv = 'tests/performance/data/users.csv',

    # JMeter arranca con 1 GB por defecto; 500 hilos necesitan más.
    [string]$JmeterHeap = '',

    [switch]$Warmup,
    [switch]$WarmupOnly,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

# --- Validación de niveles -------------------------------------------------
# Protección contra un "-Levels 1,50,200,500" mal parseado que llegue como
# 150200500 y haga que JMeter intente abrir millones de hilos.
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
if ($levelList.Count -eq 0) {
    throw "No hay niveles para ejecutar. Pasa '-Levels 1,50,200,500'."
}
foreach ($level in $levelList) {
    if ($level -lt 1 -or $level -gt $MaxThreads) {
        throw ("Nivel fuera de rango: {0}. Debe estar entre 1 y {1} usuarios. " +
               "Revisa el paso de -Levels (con 'powershell -File' usa solo comas, " +
               "sin espacios).") -f $level, $MaxThreads
    }
}
Write-Host ("Niveles: {0}" -f ($levelList -join ', ')) -ForegroundColor DarkGray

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

if ($JmeterHeap) {
    $env:HEAP = $JmeterHeap
} elseif (-not $env:HEAP) {
    $env:HEAP = '-Xms2g -Xmx4g -XX:MaxMetaspaceSize=512m'
}

$jmx = Join-Path $root 'tests/performance/flow.jmx'
$csv = (Resolve-Path $UsersCsv).Path
$results = Join-Path $root 'results'
$htmlRoot = Join-Path $results 'html'
$summary = Join-Path $results 'summary.csv'
$manifestDir = Join-Path $results 'manifest'
New-Item -ItemType Directory -Path $results, $htmlRoot, $manifestDir -Force | Out-Null

# Ramp-up gradual por nivel (segundos). Niveles no listados usan 60 s.
$rampMap = @{ 1 = 1; 50 = 60; 200 = 120; 500 = 180 }

$csvUsers = (Get-Content $csv | Measure-Object -Line).Lines
if ($csvUsers -lt 1) {
    throw "El CSV de usuarios está vacío: $csv"
}

if ($Warmup) {
    Write-Host "Calentamiento (1 usuario, 30 s, resultados descartados)..." -ForegroundColor Cyan
    $warmJtl = Join-Path $results '_warmup.jtl'
    $warmDir = Join-Path $results '_warmup-report'
    Remove-Item $warmJtl -Force -ErrorAction SilentlyContinue
    Remove-Item $warmDir -Recurse -Force -ErrorAction SilentlyContinue

    & $Jmeter -n -t $jmx -l $warmJtl -e -o $warmDir `
        "-Jusers=1" "-Jramp=1" "-Jduration=30" `
        "-Jhost=$TargetHost" "-Jport=$Port" "-JusersCsv=$csv"

    if ($LASTEXITCODE -ne 0) {
        throw "JMeter falló (exit $LASTEXITCODE) en el calentamiento."
    }

    Remove-Item $warmJtl, $warmDir -Recurse -Force -ErrorAction SilentlyContinue
}

if ($WarmupOnly) {
    Write-Host "Calentamiento completado; no se ejecutaron mediciones." -ForegroundColor Green
    exit 0
}

# --- Salud del stack entre repeticiones ------------------------------------
# Con 200/500 usuarios la base puede saturar y dejar un contenedor "unhealthy".
# Se espera a que se recupere; si no vuelve, se reinicia y se deja constancia.
function Wait-StackHealthy {
    param([int]$TimeoutSeconds = 90)

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $bad = @()
    while ((Get-Date) -lt $deadline) {
        $bad = @()
        $lines = & docker ps --format '{{.Names}}|{{.Status}}' 2>$null
        foreach ($line in $lines) {
            $parts = $line -split '\|', 2
            if ($parts.Count -eq 2 -and $parts[1] -match 'unhealthy') {
                $bad += $parts[0]
            }
        }
        if ($bad.Count -eq 0) { return }
        Start-Sleep -Seconds 5
    }

    Write-Warning ("Contenedores aún unhealthy tras {0}s: {1}. Se reinician." -f $TimeoutSeconds, ($bad -join ', '))
    $log = Join-Path $root 'results/lab5-warnings.log'
    "[{0}] unhealthy: {1}" -f (Get-Date).ToString('o'), ($bad -join ', ') |
        Add-Content -Path $log -Encoding utf8
    foreach ($name in $bad) {
        & docker restart $name | Out-Null
    }
    Start-Sleep -Seconds 20
}

$warnedCsv = $false
foreach ($level in $levelList) {
    if (-not $warnedCsv -and $level -gt $csvUsers) {
        Write-Warning "El CSV tiene $csvUsers usuarios y el nivel es $level; las cuentas se reciclarán."
        $warnedCsv = $true
    }

    $ramp = if ($rampMap.ContainsKey($level)) { $rampMap[$level] } else { 60 }
    $duration = $ramp + $SteadySeconds

    for ($rep = 1; $rep -le $Repeats; $rep++) {
        $jtl = Join-Path $results "$Phase-$level-r$rep.jtl"
        $reportDir = Join-Path $htmlRoot "$Phase-$level-r$rep"

        if ((Test-Path $jtl) -and -not $Force) {
            Write-Host "Existe $jtl; se omite (usa -Force para repetir)." -ForegroundColor Yellow
            continue
        }

        Remove-Item $jtl -Force -ErrorAction SilentlyContinue
        Remove-Item $reportDir -Recurse -Force -ErrorAction SilentlyContinue

        $manifest = [ordered]@{
            timestamp   = (Get-Date).ToString('o')
            phase       = $Phase
            users       = $level
            rep         = $rep
            ramp_s      = $ramp
            steady_s    = $SteadySeconds
            duration_s  = $duration
            host        = $TargetHost
            port        = $Port
            users_csv   = (Split-Path $csv -Leaf)
            csv_accounts = $csvUsers
            jmeter      = $Jmeter
            heap        = $env:HEAP
            jmx         = 'tests/performance/flow.jmx'
        }
        $manifest | ConvertTo-Json | Set-Content -Path (Join-Path $manifestDir "$Phase-$level-r$rep.json") -Encoding utf8

        Write-Host ""
        Write-Host "=== $Phase | $level usuarios | ramp ${ramp}s | estable ${SteadySeconds}s | total ${duration}s | rep $rep ===" -ForegroundColor Cyan

        & $Jmeter -n -t $jmx -l $jtl -e -o $reportDir `
            "-Jusers=$level" "-Jramp=$ramp" "-Jduration=$duration" `
            "-Jhost=$TargetHost" "-Jport=$Port" "-JusersCsv=$csv"

        if ($LASTEXITCODE -ne 0) {
            throw "JMeter falló (exit $LASTEXITCODE) en $Phase/$level/rep$rep."
        }

        & $Python (Join-Path $root 'tests/performance/summarize.py') $jtl `
            --phase $Phase --users $level --rep $rep `
            --steady-seconds $SteadySeconds `
            --append $summary --replace

        if ($LASTEXITCODE -ne 0) {
            throw "summarize.py falló (exit $LASTEXITCODE) en $Phase/$level/rep$rep."
        }

        # Detección temprana de un fallo sistemático (p. ej. cuentas que no
        # existen tras un -Fresh): errores casi totales con latencias mínimas.
        $total = Import-Csv $summary |
            Where-Object { $_.phase -eq $Phase -and $_.users -eq "$level" -and $_.rep -eq "$rep" -and $_.label -eq 'TOTAL' } |
            Select-Object -First 1
        if ($total) {
            $errPct = [double]$total.error_pct
            $avgMs = [double]$total.avg_ms
            $r429 = [double]$total.http_429_pct
            if ($errPct -gt 80 -and $avgMs -lt 20 -and $r429 -lt 50) {
                throw ("Errores sistemáticos en {0}/{1}/rep{2}: {3:N1}% con {4:N1} ms de promedio. " +
                       "Suele indicar cuentas inexistentes (ejecuta setup-data.py tras 'stack.ps1 -Fresh') " +
                       "o el stack caído.") -f $Phase, $level, $rep, $errPct, $avgMs
            }
        }

        Wait-StackHealthy
    }
}

Write-Host ""
Write-Host "Listo. Datos en $results, resumen en $summary" -ForegroundColor Green
exit 0
