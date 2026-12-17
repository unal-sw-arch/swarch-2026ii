param(
    [Parameter(Mandatory)][ValidateSet('before','after')][string]$Phase
)
$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$privateEnv = Join-Path $projectRoot '.env'
if (-not (Test-Path -LiteralPath $privateEnv -PathType Leaf)) { throw 'Falta el .env del proyecto' }
$env:NEXOPLAY_ENV_FILE = $privateEnv
$env:STREAMING_CPU_CORES = '2'
$env:STREAMING_MEMORY_LIMIT = '2g'
$env:STREAMING_REPLICAS = $(if ($Phase -eq 'before') { '1' } else { '2' })
$env:STREAMING_LB_CPU_CORES = '1'
$env:STREAMING_LB_MEMORY_LIMIT = '256m'
$compose = @('--project-name','mvp1','--env-file',$privateEnv,'-f',"$projectRoot/compose.yaml",'-f',"$projectRoot/lab05/$Phase/compose.yaml")
docker compose @compose config --quiet
if ($LASTEXITCODE -ne 0) { throw 'Configuración de fase inválida' }
docker compose @compose stop streaming-load-balancer streaming-service
if ($LASTEXITCODE -ne 0) { throw 'No se pudo liberar el puerto de Streaming' }
$services = @('streaming-service')
if ($Phase -eq 'after') { $services += 'streaming-load-balancer' }
docker compose @compose up -d --no-deps --wait --scale "streaming-service=$env:STREAMING_REPLICAS" @services
if ($LASTEXITCODE -ne 0) { throw 'La arquitectura solicitada no quedó saludable' }
docker compose @compose ps @services
