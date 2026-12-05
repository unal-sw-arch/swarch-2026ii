# =============================================================================
# Laboratorio 4 - Verificación de segmentación de red
#
# Comprueba, desde los contenedores reales del stack, que:
#   - En modo "baseline" (red plana) web-ssr alcanza los servicios de datos.
#   - En modo "segmented" web-ssr NO alcanza datos ni mensajería, pero sí el
#     gateway, y el gateway sigue alcanzando los servicios de lógica.
#
# Uso:
#   .\scripts\lab4\verify-segmentation.ps1 -Mode baseline
#   .\scripts\lab4\verify-segmentation.ps1 -Mode segmented
#
# El stack debe estar levantado con docker-compose.p2.yml. Los contenedores
# tienen nombres fijos, así que se puede ejecutar desde la raíz de g3-H-PanTech.
# =============================================================================
param(
    [ValidateSet("baseline", "segmented")]
    [string] $Mode = "segmented"
)

$ErrorActionPreference = "Continue"

$Web = "panaderia-p2-web-ssr"
$Gateway = "panaderia-p2-api-gateway"
$DataTargets = @(
    @{ Name = "postgres"; Host = "postgres"; Port = 5432 },
    @{ Name = "mongodb"; Host = "mongodb"; Port = 27017 },
    @{ Name = "redis"; Host = "redis"; Port = 6379 },
    @{ Name = "rabbitmq"; Host = "rabbitmq"; Port = 5672 },
    @{ Name = "rustfs"; Host = "rustfs"; Port = 9000 }
)

$Failures = 0

function Write-Section([string] $Title) {
    Write-Host ""
    Write-Host ("=" * 78)
    Write-Host $Title
    Write-Host ("=" * 78)
}

function Test-ContainerRunning([string] $Container) {
    $state = docker inspect -f "{{.State.Running}}" $Container 2>$null
    return ($state -eq "true")
}

function Test-TcpFromNode {
    param([string] $Container, [string] $TargetHost, [int] $Port)

    $js = "const net=require('net');const s=net.connect({host:'$TargetHost',port:$Port});const done=c=>{console.log(c);s.destroy();process.exit(0)};s.setTimeout(4000);s.on('connect',()=>done('OPEN'));s.on('timeout',()=>done('TIMEOUT'));s.on('error',e=>done('DENIED:'+e.code));"
    $output = docker exec $Container node -e $js 2>&1
    return (($output | Out-String).Trim() -split "`r?`n" | Select-Object -Last 1)
}

function Test-HttpFromWget {
    param([string] $Container, [string] $Url)

    $output = docker exec $Container wget -qO- --timeout=4 $Url 2>&1
    if ($LASTEXITCODE -eq 0) {
        return "HTTP_OK"
    }
    $text = (($output | Out-String).Trim() -split "`r?`n" | Select-Object -Last 1)
    return "HTTP_FAIL: $text"
}

function Test-Networks([string] $Container) {
    $inspect = docker inspect -f "{{json .NetworkSettings.Networks}}" $Container 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($inspect)) {
        return @()
    }
    $obj = $inspect | ConvertFrom-Json
    $names = foreach ($name in $obj.PSObject.Properties.Name) {
        # Compose prefija las redes con el nombre del proyecto: <proyecto>_edge-net.
        if ($name -match '(edge|app|data|cache|mq)-net$') { $Matches[0] } else { $name }
    }
    return @($names | Sort-Object -Unique)
}

function Assert([string] $Label, [bool] $Condition, [string] $Detail) {
    if ($Condition) {
        Write-Host ("[PASS] {0}: {1}" -f $Label, $Detail)
    } else {
        Write-Host ("[FAIL] {0}: {1}" -f $Label, $Detail)
        $script:Failures++
    }
}

Write-Host "Laboratorio 4 - Modo: $Mode"
Write-Host "Fecha: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss K')"

Write-Section "0. Contenedores requeridos"
if (-not (Test-ContainerRunning $Web)) {
    Write-Host "[ERROR] $Web no esta en ejecucion. Levanta el stack antes de probar."
    exit 2
}
Write-Host "[OK] $Web esta en ejecucion"

if ($Mode -eq "segmented" -and -not (Test-ContainerRunning $Gateway)) {
    Write-Host "[ERROR] $Gateway no esta en ejecucion. El modo segmentado necesita el borde completo."
    exit 2
}
if (Test-ContainerRunning $Gateway) {
    Write-Host "[OK] $Gateway esta en ejecucion"
} else {
    Write-Host "[SKIP] $Gateway no esta en ejecucion; se omiten las pruebas de borde."
}

Write-Section "1. Pertenencia a redes (docker inspect)"
$webNetworks = @(Test-Networks $Web)
$gwNetworks = @(Test-Networks $Gateway)
Write-Host ("{0}: {1}" -f $Web, ($webNetworks -join ", "))
if ($gwNetworks.Count -gt 0) {
    Write-Host ("{0}: {1}" -f $Gateway, ($gwNetworks -join ", "))
}

if ($Mode -eq "segmented") {
    Assert "web-ssr solo en edge-net" `
        (($webNetworks.Count -eq 1) -and ($webNetworks[0] -eq "edge-net")) `
        ("redes observadas: " + ($webNetworks -join ", "))
    if ($gwNetworks.Count -gt 0) {
        Assert "gateway sin acceso a data-net" `
            (-not ($gwNetworks -contains "data-net")) `
            ("redes observadas: " + ($gwNetworks -join ", "))
    }
}

Write-Section "2. Intentos directos desde web-ssr hacia datos y mensajeria"
$exposureCount = 0
foreach ($target in $DataTargets) {
    $result = Test-TcpFromNode -Container $Web -TargetHost $target.Host -Port $target.Port
    $opened = $result -eq "OPEN"
    if ($opened) { $exposureCount++ }

    if ($Mode -eq "baseline") {
        Assert ("baseline web-ssr -> {0}:{1}" -f $target.Host, $target.Port) `
            $opened `
            ("resultado: {0} (se esperaba OPEN en la red plana)" -f $result)
    } else {
        Assert ("segmentado web-ssr -> {0}:{1}" -f $target.Host, $target.Port) `
            (-not $opened) `
            ("resultado: {0} (se esperaba DENIED/TIMEOUT)" -f $result)
    }
}

Write-Section "3. Rutas legitimas que deben seguir funcionando"
if (Test-ContainerRunning $Gateway) {
    $gatewayHealth = Test-HttpFromWget -Container $Web -Url "http://api-gateway:8080/health"
    Assert "web-ssr -> api-gateway:8080/health" ($gatewayHealth -eq "HTTP_OK") $gatewayHealth

    foreach ($service in @(
            @{ Name = "identity-service"; Url = "http://identity-service:8002/health" },
            @{ Name = "order-service"; Url = "http://order-service:8000/health" },
            @{ Name = "kitchen-service"; Url = "http://kitchen-service:8001/health" },
            @{ Name = "reporting-service"; Url = "http://reporting-service:8003/health" }
        )) {
        $running = Test-ContainerRunning ("panaderia-p2-" + $service.Name)
        if (-not $running) {
            Write-Host ("[SKIP] {0} no esta en ejecucion" -f $service.Name)
            continue
        }
        $result = Test-HttpFromWget -Container $Gateway -Url $service.Url
        Assert ("gateway -> {0}" -f $service.Name) ($result -eq "HTTP_OK") $result
    }
} else {
    Write-Host "[SKIP] Pruebas de borde omitidas porque el gateway no esta en ejecucion."
}

Write-Section "Resumen"
if ($Mode -eq "baseline") {
    Write-Host ("Servicios de datos alcanzables desde web-ssr: {0}/{1}" -f $exposureCount, $DataTargets.Count)
    Write-Host "En el baseline se espera exposición total (red plana)."
} else {
    Write-Host ("Servicios de datos alcanzables desde web-ssr: {0}/{1}" -f $exposureCount, $DataTargets.Count)
    Write-Host "En el estado segmentado se espera 0 alcanzables desde web-ssr."
}

if ($Failures -gt 0) {
    Write-Host ("Resultado: {0} comprobacion(es) fallaron." -f $Failures)
    exit 1
}

Write-Host "Resultado: todas las comprobaciones pasaron."
exit 0
