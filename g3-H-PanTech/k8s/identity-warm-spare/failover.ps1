param(
  [string]$Namespace = "default",
  [string]$ServiceName = "identity-service",
  [string]$ActiveDeployment = "identity-active",
  [string]$StandbyDeployment = "identity-standby",
  [int]$TimeoutSeconds = 120
)

$ErrorActionPreference = "Stop"

function NowUtc { (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ") }
function Log([string]$Message) {
  $line = "[$(NowUtc)] $Message"
  $line | Tee-Object -FilePath $script:LogFile -Append
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$script:LogFile = Join-Path $PSScriptRoot "failover-$stamp.log"
"Failover log - Identity warm spare" | Set-Content -Path $script:LogFile

Log "Inicio de prueba de failover (warm spare)."
Log "Namespace=$Namespace Service=$ServiceName Active=$ActiveDeployment Standby=$StandbyDeployment"

Log "Estado antes de la falla:"
kubectl -n $Namespace get deploy,pods,svc,endpointslice -l app=identity -o wide 2>&1 | Tee-Object -FilePath $script:LogFile -Append

$activePod = kubectl -n $Namespace get pod -l app=identity,role=active -o jsonpath="{.items[0].metadata.name}"
$standbyPod = kubectl -n $Namespace get pod -l app=identity,role=standby -o jsonpath="{.items[0].metadata.name}"
Log "Pod activo: $activePod"
Log "Pod standby: $standbyPod"

Log "Verificando que el standby esta listo antes de la falla (warm state)..."
kubectl -n $Namespace wait --for=condition=Ready pod/$standbyPod --timeout=60s 2>&1 | Tee-Object -FilePath $script:LogFile -Append

$beforeEndpoint = kubectl -n $Namespace get endpointslice -l kubernetes.io/service-name=$ServiceName -o jsonpath="{range .items[*].endpoints[*]}{.addresses[0]}{' '}{end}"
Log "Endpoints del Service antes de la falla: $beforeEndpoint"

$faultAt = Get-Date
Log "FAULT_INJECTION: eliminando deployment activo $ActiveDeployment (simula caida del componente activo)."
kubectl -n $Namespace scale deployment/$ActiveDeployment --replicas=0 2>&1 | Tee-Object -FilePath $script:LogFile -Append

Log "Esperando deteccion: el endpoint activo debe desaparecer del Service."
$detectedAt = $null
while (-not $detectedAt) {
  $eps = kubectl -n $Namespace get endpointslice -l kubernetes.io/service-name=$ServiceName -o jsonpath="{range .items[*].endpoints[*]}{.addresses[0]}{' '}{end}" 2>$null
  $activeGone = -not ($eps -match [regex]::Escape(($beforeEndpoint.Trim().Split(' ')[0])))
  $activePodExists = kubectl -n $Namespace get pod -l app=identity,role=active --no-headers 2>$null
  if ($activeGone -or -not $activePodExists) {
    $detectedAt = Get-Date
    Log "DETECTED: el activo ya no recibe trafico. Endpoints actuales: $eps"
    break
  }
  if (((Get-Date) - $faultAt).TotalSeconds -gt $TimeoutSeconds) {
    throw "Timeout esperando deteccion de falla."
  }
  Start-Sleep -Seconds 2
}

Log "PROMOTION: cambiando selector del Service a role=standby."
kubectl -n $Namespace patch service $ServiceName -p '{"spec":{"selector":{"app":"identity","role":"standby"}}}' 2>&1 | Tee-Object -FilePath $script:LogFile -Append
$promotedAt = Get-Date

Log "Esperando que el Service exponga el endpoint standby..."
$recoveredAt = $null
while (-not $recoveredAt) {
  $eps = kubectl -n $Namespace get endpointslice -l kubernetes.io/service-name=$ServiceName -o jsonpath="{range .items[*].endpoints[*]}{.addresses[0]}{' '}{end}" 2>$null
  $ready = kubectl -n $Namespace get pod -l app=identity,role=standby -o jsonpath="{.items[0].status.conditions[?(@.type=='Ready')].status}" 2>$null
  if ($eps -and $eps.Trim().Length -gt 0 -and $ready -eq "True") {
    $recoveredAt = Get-Date
    Log "RECOVERED: Service apunta al standby. Endpoints: $eps"
    break
  }
  if (((Get-Date) - $faultAt).TotalSeconds -gt $TimeoutSeconds) {
    throw "Timeout esperando recuperacion."
  }
  Start-Sleep -Seconds 2
}

Log "Estado despues del failover:"
kubectl -n $Namespace get deploy,pods,svc,endpointslice -l app=identity -o wide 2>&1 | Tee-Object -FilePath $script:LogFile -Append

$detectionSeconds = [math]::Round(($detectedAt - $faultAt).TotalSeconds, 2)
$recoverySeconds = [math]::Round(($recoveredAt - $faultAt).TotalSeconds, 2)
$promotionSeconds = [math]::Round(($recoveredAt - $promotedAt).TotalSeconds, 2)

Log "RESUMEN:"
Log "  fault_injection_at_utc=$($faultAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))"
Log "  detected_at_utc=$($detectedAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))"
Log "  promoted_at_utc=$($promotedAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))"
Log "  recovered_at_utc=$($recoveredAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))"
Log "  detection_seconds=$detectionSeconds"
Log "  promotion_to_ready_seconds=$promotionSeconds"
Log "  total_recovery_seconds=$recoverySeconds"
Log "Prueba de failover completada. Log: $script:LogFile"
