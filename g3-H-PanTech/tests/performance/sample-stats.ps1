# =============================================================================
# Laboratorio 5 — muestreo de CPU/RAM durante una corrida JMeter
#
# Escribe una fila por contenedor cada N segundos hasta que exista el archivo
# "<Out>.stop". El orquestador run-all.ps1 crea ese archivo al terminar.
#
# Uso:
#   .\sample-stats.ps1 -Out docs/lab5-performance/evidence/stats-after-500.csv
# =============================================================================
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Out,

    [int]$IntervalSeconds = 10
)

$ErrorActionPreference = 'SilentlyContinue'
$stopFile = "$Out.stop"
Remove-Item $stopFile -Force -ErrorAction SilentlyContinue

$header = 'timestamp,container,cpu_percent,mem_usage,mem_percent,net_io,block_io'
$header | Set-Content -Path $Out -Encoding utf8

while (-not (Test-Path $stopFile)) {
    $timestamp = (Get-Date).ToString('o')
    $lines = & docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}},{{.MemPerc}},{{.NetIO}},{{.BlockIO}}' 2>$null
    foreach ($line in $lines) {
        if ($line) {
            "$timestamp,$line" | Add-Content -Path $Out -Encoding utf8
        }
    }
    Start-Sleep -Seconds $IntervalSeconds
}

Remove-Item $stopFile -Force -ErrorAction SilentlyContinue
