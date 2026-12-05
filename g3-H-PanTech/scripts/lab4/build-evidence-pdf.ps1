# =============================================================================
# Laboratorio 4 - Genera el PDF de evidencia a partir de los archivos reales.
#
# Requiere Microsoft Edge (o Chrome) instalado en Windows.
# Uso, desde g3-H-PanTech:
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\lab4\build-evidence-pdf.ps1
# =============================================================================
param(
    [string] $OutputPdf = "docs\lab4-seguridad\evidencia\lab4-segmentacion-red.pdf"
)

$ErrorActionPreference = "Stop"

$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
Set-Location $root

$baselinePath = Join-Path $root "docs\lab4-seguridad\evidencia\baseline.txt"
$afterPath = Join-Path $root "docs\lab4-seguridad\evidencia\after.txt"
$matrixPath = Join-Path $root "docs\lab4-seguridad\evidencia\compose-networks.txt"

foreach ($file in @($baselinePath, $afterPath, $matrixPath)) {
    if (-not (Test-Path $file)) {
        throw "No existe el archivo de evidencia: $file"
    }
}

$baseline = [System.Net.WebUtility]::HtmlEncode((Get-Content -Raw $baselinePath))
$after = [System.Net.WebUtility]::HtmlEncode((Get-Content -Raw $afterPath))
$matrix = [System.Net.WebUtility]::HtmlEncode((Get-Content -Raw $matrixPath))
$date = Get-Date -Format "yyyy-MM-dd HH:mm:ss K"

$html = @"
<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<title>Laboratorio 4 - Segmentacion de red - Panaderia Express</title>
<style>
  @page { size: A4; margin: 18mm 15mm; }
  body { font-family: "Segoe UI", Arial, sans-serif; color: #1f2933; font-size: 11px; line-height: 1.45; margin: 0; }
  h1 { font-size: 22px; margin: 0 0 4px; color: #0b3d66; }
  h2 { font-size: 15px; margin: 22px 0 8px; padding-bottom: 4px; border-bottom: 2px solid #0b3d66; color: #0b3d66; }
  h3 { font-size: 12px; margin: 14px 0 6px; color: #123f63; }
  .sub { color: #52606d; font-size: 12px; margin-bottom: 14px; }
  table { width: 100%; border-collapse: collapse; margin: 8px 0 12px; }
  th { background: #0b3d66; color: #fff; text-align: left; padding: 6px 7px; font-size: 10px; }
  td { border: 1px solid #cbd2d9; padding: 5px 7px; vertical-align: top; }
  tr:nth-child(even) td { background: #f5f7fa; }
  pre { background: #0f172a; color: #e2e8f0; padding: 10px 12px; border-radius: 5px; font-size: 9px; line-height: 1.35; white-space: pre-wrap; word-break: break-word; }
  .badge { display: inline-block; background: #e3f2fd; color: #0b3d66; border: 1px solid #90caf9; border-radius: 10px; padding: 1px 8px; font-size: 10px; }
  .note { background: #fff8e1; border-left: 4px solid #f9a825; padding: 8px 10px; margin: 10px 0; }
  .ok { color: #1b5e20; font-weight: bold; }
  .denied { color: #b71c1c; font-weight: bold; }
  img.diagram { width: 100%; max-height: 195mm; object-fit: contain; border: 1px solid #cbd2d9; border-radius: 4px; margin: 6px 0 4px; }
  .page { page-break-before: always; }
  .small { font-size: 10px; color: #52606d; }
  footer { margin-top: 18px; border-top: 1px solid #cbd2d9; padding-top: 6px; color: #7b8794; font-size: 9px; }
</style>
</head>
<body>
  <h1>Laboratorio 4 - Seguridad: segmentacion de red</h1>
  <div class="sub">Panaderia Express (Prototipo 2) - Equipo G3-H PanTech - Arquitectura de Software 2026-II</div>

  <table>
    <tr><th style="width:22%">Patron aplicado</th><td>Network Segmentation por zonas de confianza</td></tr>
    <tr><th>Tactica</th><td>Limitar acceso y reducir el movimiento lateral desde la capa de presentacion</td></tr>
    <tr><th>Integrantes</th><td>Axel Gomez Moreno, Diego Fernando Waitoto Quintero, Jaime Darley Angulo Tenorio, Yeison Camilo Aparicio Aponte</td></tr>
    <tr><th>Evidencia generada</th><td>$date</td></tr>
  </table>

  <h2>1. Vista de despliegue segmentada</h2>
  <img class="diagram" src="../segmentacion-red.png" alt="Diagrama de segmentacion de red">
  <p class="small">Fuente editable: <code>docs/lab4-seguridad/segmentacion-red.puml</code>.</p>

  <h2>2. Que cambio</h2>
  <p>La red plana <code>panaderia-net</code> se reemplazo por cinco redes: <code>edge-net</code> (presentacion y borde), <code>app-net</code> (logica), <code>data-net</code> (PostgreSQL, MongoDB y RustFS), <code>cache-net</code> (Redis, interna) y <code>mq-net</code> (RabbitMQ).</p>
  <ul>
    <li><code>web-ssr</code> quedo solo en <code>edge-net</code>: no resuelve ni alcanza los almacenes de datos.</li>
    <li><code>api-gateway</code> quedo en <code>edge-net</code>, <code>app-net</code> y <code>cache-net</code>, sin acceso a <code>data-net</code>.</li>
    <li>Los servicios de logica conservan solo las redes que necesitan; las bases, Redis y RabbitMQ quedan aislados de <code>edge-net</code>.</li>
  </ul>
  <div class="note">La segmentacion reduce el movimiento lateral. No reemplaza TLS, autenticacion ni autorizacion; el API Gateway sigue siendo el unico punto de entrada a la logica.</div>

  <h2>3. Matriz servicio - red</h2>
  <pre>$matrix</pre>

  <div class="page"></div>
  <h2>4. Baseline: red plana (antes del cambio)</h2>
  <p>Se levanto el Compose de <code>origin/main</code> con la red plana y se probo la conexion TCP directa desde <code>web-ssr</code>. Resultado: <span class="denied">5 de 5 almacenes alcanzables</span>.</p>
  <pre>$baseline</pre>

  <h2>5. Despues del cambio: estado segmentado</h2>
  <p>Con el Compose segmentado, <code>web-ssr</code> quedo solo en <code>edge-net</code>. Resultado: <span class="ok">0 de 5 almacenes alcanzables</span>, mientras las rutas legitimas siguen respondiendo HTTP 200.</p>
  <pre>$after</pre>

  <div class="page"></div>
  <h2>6. Como reproducir la evidencia</h2>
  <h3>Levantar el stack segmentado</h3>
  <pre>cd g3-H-PanTech
docker compose -p panaderia-p2 -f docker-compose.p2.yml --env-file .env.p2 up -d --build</pre>

  <h3>Ejecutar la verificacion</h3>
  <pre>powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\lab4\verify-segmentation.ps1 -Mode segmented</pre>

  <h3>Reproducir el baseline (red plana de origin/main)</h3>
  <pre>git show origin/main:g3-H-PanTech/docker-compose.p2.yml |
  Set-Content -Encoding utf8 "`$env:TEMP\panaderia-lab4-baseline-compose.yml"

docker compose -p panaderia-lab4-baseline `
  --project-directory "F:\swarch-2026ii\g3-H-PanTech" `
  -f "`$env:TEMP\panaderia-lab4-baseline-compose.yml" `
  --env-file .env.p2.example `
  up -d --no-deps postgres mongodb redis rabbitmq rustfs rustfs-perms web-ssr

powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\lab4\verify-segmentation.ps1 -Mode baseline</pre>

  <h3>Inspeccion manual de redes</h3>
  <pre>docker inspect -f '{{json .NetworkSettings.Networks}}' panaderia-p2-web-ssr
docker inspect -f '{{json .NetworkSettings.Networks}}' panaderia-p2-api-gateway</pre>

  <h2>7. Conclusion</h2>
  <ul>
    <li>El escenario de calidad se cumple: desde la presentacion ya no hay camino directo a datos ni mensajeria.</li>
    <li>Las rutas legitimas <code>web-ssr -&gt; api-gateway</code> y <code>api-gateway -&gt; kitchen-service</code> siguen respondiendo HTTP 200.</li>
    <li>La guia tecnica completa, con trade-offs y recomendaciones, esta en <code>docs/lab4-seguridad/README.md</code>.</li>
  </ul>

  <footer>Panaderia Express - G3-H PanTech - Laboratorio 4 - Evidencia generada automaticamente desde los logs reales del stack.</footer>
</body>
</html>
"@

$evidenciaDir = Join-Path $root "docs\lab4-seguridad\evidencia"
$htmlPath = Join-Path $evidenciaDir "evidencia.html"
$pdfPath = Join-Path $root $OutputPdf

$html | Set-Content -Path $htmlPath -Encoding utf8

$browsers = @(
    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
    "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe"
)
$browser = $browsers | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $browser) {
    throw "No se encontro Microsoft Edge ni Google Chrome para generar el PDF."
}

$htmlUri = "file:///" + ($htmlPath -replace "\\", "/")
if (Test-Path $pdfPath) { Remove-Item $pdfPath -Force }

& $browser --headless=new --disable-gpu --no-pdf-header-footer --print-to-pdf="$pdfPath" $htmlUri 2>$null
Start-Sleep -Seconds 2

if (-not (Test-Path $pdfPath)) {
    & $browser --headless --disable-gpu --no-pdf-header-footer --print-to-pdf="$pdfPath" $htmlUri 2>$null
    Start-Sleep -Seconds 2
}

if (-not (Test-Path $pdfPath)) {
    throw "No se pudo generar el PDF en $pdfPath"
}

$size = (Get-Item $pdfPath).Length
Write-Host "PDF generado: $pdfPath ($size bytes)"
