# =============================================================================
# Laboratorio 5 — estado de la matriz en curso
#
# Lee results/summary.csv y results/manifest/ y muestra:
#   - cuántas corridas van de 24,
#   - la corrida en curso (manifiesto sin fila TOTAL),
#   - el resumen por fase/nivel,
#   - una estimación de tiempo restante.
#
# Uso:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/progress.ps1
#   powershell ... -File tests/performance/progress.ps1 -Watch   # se refresca cada 30 s
# =============================================================================
[CmdletBinding()]
param(
    [switch]$Watch,
    [int]$RefreshSeconds = 30
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$summary = Join-Path $root 'results/summary.csv'
$manifestDir = Join-Path $root 'results/manifest'

$phases = @('before', 'after')
$levels = @(1, 50, 200, 500)
$repsPerLevel = 3

# Duración esperada por corrida (ramp + ventana estable + resumen + reporte).
$expectedSeconds = @{ 1 = 145; 50 = 205; 200 = 265; 500 = 330 }

function Show-Progress {
    $total = $phases.Count * $levels.Count * $repsPerLevel
    $rows = @()
    if (Test-Path $summary) {
        $rows = Import-Csv $summary | Where-Object { $_.label -eq 'TOTAL' }
    }

    $done = @{}
    foreach ($row in $rows) {
        $done["$($row.phase)|$($row.users)|$($row.rep)"] = $row
    }

    # Corrida en curso: manifiesto escrito por run.ps1 antes de lanzar JMeter.
    $inProgress = $null
    if (Test-Path $manifestDir) {
        $latest = Get-ChildItem $manifestDir -Filter '*.json' |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($latest) {
            $key = $latest.BaseName -replace '-r(\d+)$', '|$1'   # before-50-r2 -> before-50|2
            $key = $key -replace '^([a-z]+)-(\d+)\|(\d+)$', '$1|$2|$3'
            if (-not $done.ContainsKey($key)) {
                $inProgress = "$($latest.BaseName) (iniciada $($latest.LastWriteTime.ToString('HH:mm:ss')))"
            }
        }
    }

    $pct = if ($total) { [math]::Round($done.Count / $total * 100) } else { 0 }

    Write-Host ""
    Write-Host ("=== Laboratorio 5 - {0} ===" -f (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Cyan
    Write-Host ("Corridas completadas: {0}/{1} ({2} %)   En curso: {3}" -f $done.Count, $total, $pct, ($(if ($inProgress) { $inProgress } else { '-' })))

    # Tiempo restante estimado.
    $remaining = 0
    foreach ($phase in $phases) {
        foreach ($level in $levels) {
            for ($rep = 1; $rep -le $repsPerLevel; $rep++) {
                if (-not $done.ContainsKey("$phase|$level|$rep")) {
                    $remaining += $expectedSeconds[$level]
                }
            }
        }
    }
    $eta = (Get-Date).AddSeconds($remaining)
    Write-Host ("Tiempo restante estimado: ~{0:N0} min  (ETA {1})" -f ($remaining / 60), $eta.ToString('HH:mm'))

    Write-Host ""
    $header = "{0,-6} {1,6} {2,5} {3,11} {4,11} {5,11} {6,8}" -f 'Fase', 'Users', 'Reps', 'Lat.prom', 'p95', 'req/s', 'Error%'
    Write-Host $header -ForegroundColor DarkGray
    Write-Host ('-' * 64) -ForegroundColor DarkGray

    foreach ($phase in $phases) {
        foreach ($level in $levels) {
            $subset = @()
            for ($rep = 1; $rep -le $repsPerLevel; $rep++) {
                if ($done.ContainsKey("$phase|$level|$rep")) {
                    $subset += $done["$phase|$level|$rep"]
                }
            }
            if ($subset.Count -eq 0) {
                Write-Host ("{0,-6} {1,6} {2,5} {3,11} {4,11} {5,11} {6,8}" -f $phase, $level, '0/3', '-', '-', '-', '-')
                continue
            }
            $avg = ($subset | ForEach-Object { [double]$_.avg_ms } | Measure-Object -Average).Average
            $p95 = ($subset | ForEach-Object { [double]$_.p95_ms } | Measure-Object -Average).Average
            $rps = ($subset | ForEach-Object { [double]$_.throughput_rps } | Measure-Object -Average).Average
            $err = ($subset | ForEach-Object { [double]$_.error_pct } | Measure-Object -Average).Average
            $color = if ($err -ge 1) { 'Yellow' } else { 'Gray' }
            Write-Host ("{0,-6} {1,6} {2,5} {3,11:N1} {4,11:N1} {5,11:N1} {6,8:N2}" -f $phase, $level, "$($subset.Count)/3", $avg, $p95, $rps, $err) -ForegroundColor $color
        }
    }
    Write-Host ""
}

if (-not $Watch) {
    Show-Progress
    exit 0
}

while ($true) {
    Clear-Host
    Show-Progress
    Start-Sleep -Seconds $RefreshSeconds
}
