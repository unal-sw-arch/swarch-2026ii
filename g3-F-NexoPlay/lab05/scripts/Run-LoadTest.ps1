param(
    [Parameter(Mandatory)][ValidateSet('baseline','lb1','lb2')][string]$Architecture,
    [Parameter(Mandatory)][Guid]$VideoId,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunId,
    [string]$BaseUrl = 'http://127.0.0.1:8082',
    [ValidateSet(1,50,200,500)][int]$Users = 200,
    [ValidateRange(0,3600)][int]$RampSeconds = 60,
    [ValidateRange(1,3600)][int]$SteadySeconds = 300,
    [string]$CacheCondition = 'warm Redis playlists; OS/MinIO cache uncontrolled',
    [switch]$Docker,
    [string]$JMeter = 'jmeter',
    [switch]$FunctionalOnly
)
$ErrorActionPreference = 'Stop'
$featureRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$reference = Get-Content -Raw -LiteralPath (Join-Path $featureRoot 'lab05/baseline.json') | ConvertFrom-Json
$mainRef = git -C $featureRoot rev-parse main
if ($LASTEXITCODE -ne 0) { throw 'Cannot resolve main; investigate before comparing.' }
git -C $featureRoot merge-base --is-ancestor $reference.commit $mainRef
if ($LASTEXITCODE -ne 0) { throw 'main does not descend from the recorded baseline; investigate before comparing.' }
$baselineChanges = @(git -C $featureRoot diff --name-only $reference.commit $mainRef -- streaming_service)
if ($LASTEXITCODE -ne 0) { throw 'Cannot compare main with the recorded baseline.' }
if ($baselineChanges.Count -gt 0) { throw 'Streaming source differs from the recorded baseline; review the experimental protocol before comparing.' }
$runDirectory = Join-Path $featureRoot "artifacts/lab05/$RunId"
if (Test-Path -LiteralPath $runDirectory) { throw 'Use a new RunId; existing evidence will not be overwritten.' }
New-Item -ItemType Directory -Path $runDirectory -Force | Out-Null
$hashes = Get-ChildItem -LiteralPath (Join-Path $featureRoot 'lab05/jmeter') -File | ForEach-Object {
    [ordered]@{ file = $_.Name; sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
}
$manifest = [ordered]@{
    architecture = $Architecture; baseline_commit = $mainRef; feature_head = (git -C $featureRoot rev-parse HEAD)
    working_tree_status = @(git -C $featureRoot status --porcelain=v1)
    created_utc = (Get-Date).ToUniversalTime().ToString('o'); video_id = $VideoId.ToString()
    users = $Users; ramp_seconds = $RampSeconds; steady_seconds = $SteadySeconds
    base_url = $BaseUrl; cache_condition = $CacheCondition; functional_only = $FunctionalOnly.IsPresent
    generator = $(if ($Docker) { 'nexoplay-lab05-jmeter:local, 2 CPUs, 3 GiB; same limits for every architecture' } else { $JMeter })
    plan_files = @($hashes)
    note = 'Capture deployment image IDs, effective limits, Docker host resources and dependency metrics alongside this manifest. Architecture is an operator-supplied label, not automatic topology detection.'
}
$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $runDirectory 'run.json') -Encoding utf8
$relative = "artifacts/lab05/$RunId"
$jmeterArguments = @('-n','-t','lab05/jmeter/streaming-playback.jmx','-q','lab05/jmeter/lab05.properties',
    "-Jbase_url=$BaseUrl", "-Jvideo_id=$VideoId", "-Jusers=$Users", "-Jramp_seconds=$RampSeconds",
    "-Jsteady_seconds=$SteadySeconds", "-Jrun_id=$RunId", "-Jfunctional_only=$($FunctionalOnly.IsPresent.ToString().ToLowerInvariant())",
    '-l',"$relative/results.jtl",'-j',"$relative/jmeter.log")
Push-Location $featureRoot
try {
    if ($Docker) {
        & docker run --rm --cpus 2 --memory 3g --mount "type=bind,source=$featureRoot,target=/work" nexoplay-lab05-jmeter:local @jmeterArguments
    } else {
        & $JMeter @jmeterArguments
    }
    if ($LASTEXITCODE -ne 0) { throw "JMeter exited with code $LASTEXITCODE; inspect $runDirectory" }
    $summary = & python lab05/scripts/analyze_jtl.py "$relative/results.jtl" --users $Users --ramp-seconds $RampSeconds --steady-seconds $SteadySeconds
    $accepted = $LASTEXITCODE -eq 0
    $summary | Set-Content -LiteralPath (Join-Path $runDirectory 'summary.json') -Encoding utf8
    Write-Output $summary
    if (-not $accepted -and -not $FunctionalOnly) { throw 'Run did not satisfy qualification/SLO checks; preserve the evidence and inspect summary.json.' }
    if ($FunctionalOnly) { Write-Output 'Functional smoke only: no performance acceptance is claimed.' }
} finally { Pop-Location }
