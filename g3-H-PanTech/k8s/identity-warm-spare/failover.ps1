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
if ($LASTEXITCODE -ne 0 -or -not $activePod -or -not $standbyPod) {
  throw "Active and standby Pods must both exist before the test."
}
Log "Pod activo: $activePod"
Log "Pod standby: $standbyPod"

Log "Verificando que el standby esta listo antes de la falla (warm state)..."
kubectl -n $Namespace wait --for=condition=Ready pod/$standbyPod --timeout=60s 2>&1 | Tee-Object -FilePath $script:LogFile -Append
if ($LASTEXITCODE -ne 0) {
  throw "Standby Pod is not Ready."
}

$beforeEndpoint = kubectl -n $Namespace get endpointslices -l kubernetes.io/service-name=$ServiceName -o jsonpath="{range .items[*].endpoints[*]}{.addresses[0]}{' '}{end}"
if ($LASTEXITCODE -ne 0 -or -not $beforeEndpoint.Trim()) {
  throw "The active Service must have a ready endpoint before fault injection."
}
$activeIP = kubectl -n $Namespace get pod $activePod -o jsonpath="{.status.podIP}"
$standbyIP = kubectl -n $Namespace get pod $standbyPod -o jsonpath="{.status.podIP}"
if ($LASTEXITCODE -ne 0 -or -not $activeIP -or -not $standbyIP -or
    (($beforeEndpoint -split '\s+') -notcontains $activeIP)) {
  throw "Service endpoint does not match the active Pod, or a Pod IP is missing."
}
Log "Endpoints del Service antes de la falla: $beforeEndpoint"

$faultAt = Get-Date
Log "FAULT_INJECTION: eliminando deployment activo $ActiveDeployment (simula caida del componente activo)."
kubectl -n $Namespace scale deployment/$ActiveDeployment --replicas=0 2>&1 | Tee-Object -FilePath $script:LogFile -Append
if ($LASTEXITCODE -ne 0) {
  throw "Could not inject the controlled failure by scaling the active Deployment."
}

Log "Esperando deteccion: el endpoint activo debe desaparecer del Service."
$detectedAt = $null
while (-not $detectedAt) {
  $eps = kubectl -n $Namespace get endpointslices -l kubernetes.io/service-name=$ServiceName -o jsonpath="{range .items[*].endpoints[*]}{.addresses[0]}{' '}{end}" 2>$null
  $activeGone = ($eps -split '\s+') -notcontains $activeIP
  if ($activeGone) {
    $detectedAt = Get-Date
    Log "DETECTED: el endpoint activo desaparecio del Service. Endpoints actuales: $eps"
    break
  }
  if (((Get-Date) - $faultAt).TotalSeconds -gt $TimeoutSeconds) {
    throw "Timeout esperando deteccion de falla."
  }
  Start-Sleep -Seconds 2
}

Log "PROMOTION: cambiando selector del Service a role=standby."
$patchFile = [System.IO.Path]::GetTempFileName()
try {
  $patch = '{"spec":{"selector":{"app":"identity","role":"standby"}}}'
  [System.IO.File]::WriteAllText($patchFile, $patch, (New-Object System.Text.UTF8Encoding($false)))
  kubectl -n $Namespace patch service $ServiceName --type=merge --patch-file=$patchFile 2>&1 | Tee-Object -FilePath $script:LogFile -Append
  $patchExitCode = $LASTEXITCODE
} finally {
  Remove-Item -LiteralPath $patchFile -ErrorAction Stop
}
if ($patchExitCode -ne 0) {
  throw "Could not promote the standby by patching the Service selector."
}
$promotedAt = Get-Date

Log "Esperando que el Service exponga el endpoint standby..."
$recoveredAt = $null
while (-not $recoveredAt) {
  $eps = kubectl -n $Namespace get endpointslices -l kubernetes.io/service-name=$ServiceName -o jsonpath="{range .items[*].endpoints[*]}{.addresses[0]}{' '}{end}" 2>$null
  $ready = kubectl -n $Namespace get pod -l app=identity,role=standby -o jsonpath="{.items[0].status.conditions[?(@.type=='Ready')].status}" 2>$null
  if ((($eps -split '\s+') -contains $standbyIP) -and $ready -eq "True") {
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
