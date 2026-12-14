<#
Prueba controlada del circuit breaker de Brevo (Escenario 1).

Requisitos:
  - rabbitmq y notifications_service arriba (docker compose up -d)
  - simulador brevo_fault arriba (docker compose --profile fault up -d brevo_fault)
  - BREVO_BASE_URL=http://brevo_fault:8099 en notifications_service/.env y servicio recreado

Ejecutar desde notifications_service\ :
  .\tools\prueba_breaker_brevo.ps1

La evidencia queda en tools\evidencia\<fecha-hora>\. No subir esa carpeta al repo.
#>
param(
    [int]$Mensajes = 20,
    [int]$SegundosCaida = 90,
    [double]$IntervaloSeg = 0.5,
    [int]$TimeoutRecuperacionSeg = 240
)

$ErrorActionPreference = "Stop"
$sim = "http://127.0.0.1:8099"
$runId = Get-Date -Format "yyyyMMddHHmmss"
$out = Join-Path $PSScriptRoot "evidencia\$runId"
New-Item -ItemType Directory -Force -Path $out | Out-Null
$logFile = Join-Path $out "eventos.txt"

function Log([string]$msg) {
    $line = "{0} {1}" -f (Get-Date -Format "o"), $msg
    Add-Content -Path $logFile -Value $line
    Write-Host $line
}

function Set-BrevoMode([string]$mode) {
    $body = @{ mode = $mode } | ConvertTo-Json
    Invoke-RestMethod "$sim/control/mode" -Method Post -ContentType "application/json" -Body $body | Out-Null
    Log "modo_brevo -> $mode"
}

# 1. Verificaciones: nunca publicar contra Brevo real
$baseUrl = (docker exec notifications_service printenv BREVO_BASE_URL).Trim()
if ($baseUrl -ne "http://brevo_fault:8099") {
    throw "BREVO_BASE_URL es '$baseUrl'. Debe ser http://brevo_fault:8099 para no tocar Brevo real."
}
Invoke-RestMethod "$sim/control/mode" | Out-Null   # falla si el simulador no está arriba
Log "verificado: notifications_service apunta al simulador y el simulador responde"

# 2. Reinicio limpio del simulador
Invoke-RestMethod "$sim/control/reset" -Method Post | Out-Null
Log "simulador reiniciado"

# 3. Publicador que corre dentro del contenedor (evita las comillas de PowerShell)
$pyPath = Join-Path $out "publicar.py"
@'
import json
import sys
import time
import urllib.request

n = int(sys.argv[1])
prefix = sys.argv[2]
interval = float(sys.argv[3])

for i in range(1, n + 1):
    msg = {
        "message_id": f"{prefix}-{i:04d}-0000-0000-000000000000",
        "type": "event.cancelled",
        "source": "events",
        "occurred_at": "2026-12-13T10:00:00Z",
        "recipients": [{"email": f"carga{i:02d}@unal.edu.co", "name": f"Carga {i:02d}"}],
        "data": {
            "event_name": f"Evento de carga {i:02d}",
            "place": "Edificio 401",
            "datetime_start": "2026-12-20T20:00:00Z",
        },
    }
    req = urllib.request.Request(
        "http://127.0.0.1:8090/dev/publish",
        data=json.dumps(msg).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req) as r:
        print(r.status, msg["message_id"], flush=True)
    time.sleep(interval)
'@ | Set-Content -Encoding utf8 $pyPath
docker cp $pyPath notifications_service:/tmp/publicar.py | Out-Null

# 4. Caída de Brevo y publicación de la ráfaga
Set-BrevoMode "unavailable"
Log "publicando $Mensajes mensajes con Brevo caído"
docker exec notifications_service python /tmp/publicar.py $Mensajes $runId $IntervaloSeg |
    Tee-Object -FilePath (Join-Path $out "publicados.txt")
if ($LASTEXITCODE -ne 0) { throw "falló la publicación; revisar que DEV_ENDPOINTS=true" }
Log "publicación terminada; caída de $SegundosCaida s"
Start-Sleep -Seconds $SegundosCaida

# 5. Recuperación de Brevo
Set-BrevoMode "ok"

# 6. Esperar la entrega de todos los destinatarios
$inicio = Get-Date
$entregados = 0
while (((Get-Date) - $inicio).TotalSeconds -lt $TimeoutRecuperacionSeg) {
    Start-Sleep -Seconds 3
    $simLog = Invoke-RestMethod "$sim/control/log"
    $entregados = @($simLog | Where-Object { $_.status -eq 201 } | Select-Object -ExpandProperty to -Unique).Count
    if ($entregados -ge $Mensajes) { break }
}
Log "destinatarios entregados (únicos): $entregados de $Mensajes"

# 7. Evidencia cruda
Invoke-RestMethod "$sim/control/log" | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $out "simulador_log.json")
Invoke-RestMethod "$sim/control/stats" | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $out "simulador_stats.json")
docker compose logs notifications_service --no-color | Set-Content (Join-Path $out "servicio_logs.txt")
docker exec rabbitmq rabbitmqctl list_queues name messages | Set-Content (Join-Path $out "colas.txt")

# 8. Resumen
$simLog = Invoke-RestMethod "$sim/control/log"
$llamadasCaida = @($simLog | Where-Object { $_.mode -eq "unavailable" -and $_.status }).Count
$llamadasOk = @($simLog | Where-Object { $_.mode -eq "ok" -and $_.status }).Count
$porDestino = @($simLog | Where-Object { $_.status -eq 201 } | Group-Object to)
$duplicados = @($porDestino | Where-Object { $_.Count -gt 1 }).Count

$resumen = [ordered]@{
    run                      = $runId
    mensajes                 = $Mensajes
    llamadas_con_brevo_caido = $llamadasCaida
    llamadas_con_brevo_ok    = $llamadasOk
    entregados_unicos        = $porDestino.Count
    destinatarios_duplicados = $duplicados
}
$resumen | ConvertTo-Json | Set-Content (Join-Path $out "resumen.json")
foreach ($k in $resumen.Keys) { Log "$k : $($resumen[$k])" }

Log "eventos del breaker en los logs del servicio:"
Get-Content (Join-Path $out "servicio_logs.txt") |
    Select-String "Circuit breaker|diferidos|Reintentos agotados" |
    ForEach-Object { Log "  $($_.Line)" }

Log "fin de la prueba. Evidencia en $out"
