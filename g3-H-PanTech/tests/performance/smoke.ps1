# =============================================================================
# Laboratorio 5 — verificación funcional de punta a punta
#
# Recorre el mismo flujo que el plan JMeter, con un solo usuario:
#   login -> menú -> crear pedido -> consultar estado
#
# Sirve como evidencia de que la arquitectura (con o sin balanceador) sigue
# funcionando antes de medir. No genera carga.
#
# Uso:
#   .\smoke.ps1
#   .\smoke.ps1 -Base http://192.168.1.10:8080
# =============================================================================
[CmdletBinding()]
param(
    [string]$Base = 'http://localhost:8080',
    [string]$Email = 'cliente@demo.com',
    [string]$Password = 'Demo1234!',
    [string]$ProductId = 'p-cafe-americano',
    [string]$StatsUrl = 'http://localhost:8404/;csv'
)

$ErrorActionPreference = 'Stop'

function Paso([string]$name) { Write-Host "== $name" -ForegroundColor Cyan }

Paso "Login ($Email)"
$login = Invoke-RestMethod -Method Post -Uri "$Base/auth/login" `
    -ContentType 'application/json' `
    -Body (@{ email = $Email; password = $Password } | ConvertTo-Json)
if (-not $login.access_token) { throw 'El login no devolvió access_token' }
$headers = @{ Authorization = "Bearer $($login.access_token)" }
Write-Host "   token OK; usuario=$($login.user.email) roles=$($login.user.roles -join ',')"

Paso 'Menú'
$menu = Invoke-RestMethod -Uri "$Base/menu" -Headers $headers
if ($menu.Count -lt 1) { throw 'El menú llegó vacío' }
$product = $menu | Where-Object { $_.product_id -eq $ProductId } | Select-Object -First 1
if (-not $product) { throw "El producto $ProductId no está en el menú" }
Write-Host "   $($menu.Count) productos; usando $($product.product_id) ($($product.name))"

Paso 'Crear pedido'
$orderBody = @{
    order_type = 'para_llevar'
    items      = @(@{ product_id = $ProductId; quantity = 1 })
} | ConvertTo-Json -Depth 5
$order = Invoke-RestMethod -Method Post -Uri "$Base/orders" -Headers $headers `
    -ContentType 'application/json' -Body $orderBody
if (-not $order.id) { throw 'El pedido no devolvió id' }
Write-Host "   pedido=$($order.id) estado=$($order.status) total=$($order.total)"

Paso 'Consultar estado'
$status = Invoke-RestMethod -Uri "$Base/orders/$($order.id)/status" -Headers $headers
if (-not $status.status) { throw 'El estado no llegó' }
Write-Host "   estado=$($status.status) actualizado=$($status.updated_at)"

Paso 'Balanceo (si la consola de HAProxy está disponible)'
try {
    $csv = Invoke-RestMethod -Uri $StatsUrl -TimeoutSec 3
    $servers = ($csv -split "`n") | Where-Object { $_ -match '^order_back,order-' }
    if ($servers) {
        foreach ($line in $servers) {
            $cols = $line -split ','
            Write-Host ("   {0}: estado={1} sesiones={2}" -f $cols[1], $cols[17], $cols[4])
        }
    } else {
        Write-Host '   (sin backend order_back en las estadísticas)'
    }
} catch {
    Write-Host '   (consola de HAProxy no disponible; fase before o LB apagado)'
}

Write-Host ""
Write-Host 'SMOKE OK: el flujo real funciona.' -ForegroundColor Green
