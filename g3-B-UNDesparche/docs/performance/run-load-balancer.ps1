param(
    [ValidateSet('one', 'two')]
    [string]$Mode = 'two',
    [string]$RunId = ([DateTime]::UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'"))
)

$ErrorActionPreference = 'Stop'
if ($RunId -notmatch '^[A-Za-z0-9_-]+$') { throw 'RunId may contain only letters, numbers, underscores, and hyphens.' }
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$evidence = Join-Path $PSScriptRoot 'evidence\load-balancer'
$composeFiles = @('-f', 'docker-compose.yml', '-f', 'docs/performance/docker-compose.load-balancer.yml')

function Invoke-DockerLogged {
    param([string[]]$Arguments, [string]$LogPath)
    $previousPreference = $ErrorActionPreference
    try {
        # Windows PowerShell 5.1 treats Docker's progress output on stderr as an
        # ErrorRecord when $ErrorActionPreference is Stop. Preserve only the
        # native message so PowerShell's local stack trace does not pollute logs.
        $ErrorActionPreference = 'Continue'
        $output = & docker @Arguments 2>&1
        $exitCode = $LASTEXITCODE
        $lines = foreach ($entry in $output) {
            if ($entry -is [System.Management.Automation.ErrorRecord]) { $entry.Exception.Message }
            else { [string]$entry }
        }
        $lines | ForEach-Object { $_.TrimEnd() } | Out-File -FilePath $LogPath -Encoding utf8 -ErrorAction Stop
        return $exitCode
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
}

function Get-ContainerResourceSnapshot {
    param([string]$Container)
    $raw = & docker inspect $Container 2>$null
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect effective resource limits for $Container." }
    $info = ($raw -join "`n" | ConvertFrom-Json)[0]
    $hostConfig = $info.HostConfig
    return [ordered]@{
        configured_image = [string]$info.Config.Image
        container_image_id = [string]$info.Image
        cpu_nano_cpus = [int64]$hostConfig.NanoCpus
        memory_bytes = [int64]$hostConfig.Memory
        cpu_quota = [int64]$hostConfig.CpuQuota
        cpu_period = [int64]$hostConfig.CpuPeriod
    }
}

if ($Mode -eq 'one') {
    $composeFiles += @('-f', 'docs/performance/docker-compose.load-balancer-single.yml')
}

New-Item -ItemType Directory -Force -Path $evidence | Out-Null
Push-Location $repoRoot
$restoreFiles = $null
try {
    # Restore the supported Compose profile that was running before the benchmark.
    $baseFile = Join-Path $repoRoot 'docker-compose.yml'
    $limitsFile = Join-Path $PSScriptRoot 'docker-compose.load-balancer.yml'
    $existing = & docker compose -f docker-compose.yml ps -q events
    if ($LASTEXITCODE -ne 0) { throw 'Cannot determine the original Events profile.' }
    if ($existing) {
        $original = & docker inspect --format '{{ index .Config.Labels `com.docker.compose.project.config_files` }}' $existing
        if ($original -eq $baseFile) {
            $restoreFiles = @('-f', 'docker-compose.yml')
        } elseif ($original -ne "$baseFile,$limitsFile") {
            throw "Unrecognized Compose profile. Use an isolated benchmark project to preserve custom settings."
        }
    }
    if ($Mode -eq 'one' -and -not $restoreFiles) {
        $restoreFiles = @('-f', 'docker-compose.yml', '-f', 'docs/performance/docker-compose.load-balancer.yml')
    }
    if ($Mode -eq 'one') {
        $removeArgs = @('compose') + $composeFiles + @('--profile', 'load-balancer-two', 'rm', '--stop', '--force', 'events-replica')
        $removeExit = Invoke-DockerLogged -Arguments $removeArgs -LogPath (Join-Path $evidence "$RunId-compose-rm.log")
        if ($removeExit -ne 0) { throw "Could not remove the two-instance replica; see $RunId-compose-rm.log" }
    }

    $upArgs = @('compose') + $composeFiles + @('up', '-d', '--build')
    $upExit = Invoke-DockerLogged -Arguments $upArgs -LogPath (Join-Path $evidence "$RunId-compose-up.log")
    if ($upExit -ne 0) { throw "Compose startup failed; see $RunId-compose-up.log" }

    $containers = @(
        'undesparche_events_1',
        'undesparche_events_lb',
        'undesparche_gateway',
        'undesparche_users_service',
        'undesparche_inventory_service'
    )
    if ($Mode -eq 'two') { $containers += 'undesparche_events_2' }

    $deadline = (Get-Date).AddMinutes(5)
    do {
        $ready = $true
        foreach ($container in $containers) {
            $state = & docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' $container 2>$null
            if ($LASTEXITCODE -ne 0 -or $state.Trim() -ne 'healthy') { $ready = $false; break }
        }
        if ($ready) {
            $workerState = & docker inspect --format '{{.State.Status}}' undesparche_events_worker 2>$null
            $ready = $LASTEXITCODE -eq 0 -and $workerState.Trim() -eq 'running'
        }
        if (-not $ready) { Start-Sleep -Seconds 5 }
    } while (-not $ready -and (Get-Date) -lt $deadline)
    if (-not $ready) { throw 'The required Events, Load Balancer, Gateway, Users, Inventory, and worker containers did not become healthy within five minutes.' }

    $resourceSnapshot = [ordered]@{}
    $resourceContainers = @(
        'frontend_web',
        'undesparche_gateway',
        'undesparche_users_service',
        'undesparche_events_1',
        'undesparche_events_lb',
        'undesparche_events_worker',
        'undesparche_events_migrate',
        'undesparche_inventory_service',
        'undesparche_db',
        'rabbitmq',
        'notifications_service'
    )
    if ($Mode -eq 'two') { $resourceContainers += 'undesparche_events_2' }
    foreach ($container in $resourceContainers) {
        $resourceSnapshot[$container] = Get-ContainerResourceSnapshot -Container $container
    }

    $datasetLog = Join-Path $evidence "$RunId-dataset-preflight.log"
    $datasetArgs = @('compose') + $composeFiles + @('exec', '-T', 'gateway', 'python', '/app/tests/check_load_test_dataset.py')
    $datasetExit = Invoke-DockerLogged -Arguments $datasetArgs -LogPath $datasetLog
    if ($datasetExit -ne 0) { throw "Published Events preflight failed; see $RunId-dataset-preflight.log" }

    $jtlPath = Join-Path $evidence "$RunId.jtl"
    $jmeterLog = Join-Path $evidence "$RunId-jmeter.log"
    $reportLog = Join-Path $evidence "$RunId-report.log"
    $htmlReport = Join-Path $evidence "$RunId-html"
    $haproxyLog = Join-Path $evidence "$RunId-haproxy.log"
    $summaryPath = Join-Path $evidence "$RunId-summary.json"
    $manifestPath = Join-Path $evidence "$RunId-manifest.json"
    $previousResultFile = $env:LB_RESULTS_FILE
    $env:LB_RESULTS_FILE = "/results/$RunId.jtl"
    $jmeterContainer = "undesparche_jmeter_$RunId"
    $jmeterExit = -1
    try {
        $runArgs = @('compose') + $composeFiles + @('--profile', 'performance', 'run', '--name', $jmeterContainer, '--detach', 'jmeter-load-balancer')
        $startLog = Join-Path $evidence "$RunId-jmeter-start.log"
        $startExit = Invoke-DockerLogged -Arguments $runArgs -LogPath $startLog
        if ($startExit -ne 0) { throw "JMeter failed to start; see $startLog" }
        $resourceSnapshot[$jmeterContainer] = Get-ContainerResourceSnapshot -Container $jmeterContainer

        $waitLog = Join-Path $evidence "$RunId-jmeter-wait.log"
        $waitExit = Invoke-DockerLogged -Arguments @('wait', $jmeterContainer) -LogPath $waitLog
        if ($waitExit -ne 0) { throw "Could not wait for JMeter completion; see $waitLog" }
        $jmeterExitText = (Get-Content -Path $waitLog -Raw).Trim()
        if ($jmeterExitText -notmatch '^\d+$') { throw "JMeter exit code was not captured; see $waitLog" }
        $jmeterExit = [int]$jmeterExitText
        $jmeterLogExit = Invoke-DockerLogged -Arguments @('logs', $jmeterContainer) -LogPath $jmeterLog
        if ($jmeterLogExit -ne 0) { throw "Could not capture JMeter logs; see $jmeterLog" }
    }
    finally {
        if ($null -eq $previousResultFile) { Remove-Item Env:\LB_RESULTS_FILE -ErrorAction SilentlyContinue }
        else { $env:LB_RESULTS_FILE = $previousResultFile }
        $existingJmeter = & docker inspect $jmeterContainer 2>$null
        if ($LASTEXITCODE -eq 0) {
            $removeLog = Join-Path $evidence "$RunId-jmeter-remove.log"
            $removeExit = Invoke-DockerLogged -Arguments @('rm', $jmeterContainer) -LogPath $removeLog
            if ($removeExit -ne 0) { throw "Could not remove the completed JMeter container; see $removeLog" }
        }
    }
    if ($jmeterExit -ne 0) { throw "JMeter failed with exit code $jmeterExit; see $jmeterLog" }

    $reportArgs = @('compose') + $composeFiles + @('--profile', 'performance', 'run', '--rm', 'jmeter-load-balancer', '-g', "/results/$RunId.jtl", '-o', "/results/$RunId-html")
    $reportExit = Invoke-DockerLogged -Arguments $reportArgs -LogPath $reportLog
    if ($reportExit -ne 0) { throw "JMeter HTML report generation failed; see $reportLog" }

    $logsArgs = @('compose') + $composeFiles + @('logs', '--no-color', '--timestamps', '--since', '15m', 'events-lb')
    $logsExit = Invoke-DockerLogged -Arguments $logsArgs -LogPath $haproxyLog
    if ($logsExit -ne 0) { throw "Could not capture HAProxy logs; see $haproxyLog" }

    $dockerVersion = (& docker version --format '{{.Client.Version}} / {{.Server.Version}}' 2>$null) -join ' '
    $composeVersion = (& docker compose version --short 2>$null) -join ' '
    $postgresArgs = @('compose') + $composeFiles + @('exec', '-T', 'db', 'postgres', '--version')
    $haproxyArgs = @('compose') + $composeFiles + @('exec', '-T', 'events-lb', 'haproxy', '-v')
    $postgresVersion = (& docker @postgresArgs 2>$null) -join ' '
    $haproxyVersion = (& docker @haproxyArgs 2>$null) -join ' '
    $jmeterVersionArgs = @('compose') + $composeFiles + @('--profile', 'performance', 'run', '--rm', '--no-deps', 'jmeter-load-balancer', '-v')
    $jmeterVersionLog = Join-Path $evidence "$RunId-jmeter-version.log"
    $jmeterVersionExit = Invoke-DockerLogged -Arguments $jmeterVersionArgs -LogPath $jmeterVersionLog
    if ($jmeterVersionExit -ne 0) { throw "Could not capture the JMeter runtime version; see $RunId-jmeter-version.log" }
    $jmeterVersionOutput = Get-Content -Path $jmeterVersionLog -Raw
    $jmeterVersionMatch = [regex]::Match($jmeterVersionOutput, '(?m)^.*?\s(?<version>\d+\.\d+)\s*$')
    if (-not $jmeterVersionMatch.Success) { throw "JMeter version output was not found; see $RunId-jmeter-version.log" }
    $jmeterVersion = "Apache JMeter $($jmeterVersionMatch.Groups['version'].Value)"
    $haproxyImage = (& docker image inspect 'haproxy:3.2-alpine@sha256:7c37838c41c055e5105217cd118c26274a698c00d4a68c0b26271277f25c6b61' --format '{{.Id}} {{json .RepoDigests}}' 2>$null) -join ' '
    $postgresImage = (& docker image inspect 'postgres:15-alpine' --format '{{.Id}} {{json .RepoDigests}}' 2>$null) -join ' '
    $jmeterImage = (& docker image inspect 'justb4/jmeter:5.5' --format '{{.Id}} {{json .RepoDigests}}' 2>$null) -join ' '
    $gitStatusLines = @(& git status --porcelain=v1 --untracked-files=all)
    $gitTrackedStatusLines = @(& git status --porcelain=v1 --untracked-files=no)
    $gitStatusText = [string]::Join("`n", $gitStatusLines)
    $gitDiffText = [string]::Join("`n", @(& git diff --binary HEAD))
    $fingerprintInput = $gitStatusText + "`n--- tracked diff from HEAD ---`n" + $gitDiffText
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fingerprintBytes = [System.Text.Encoding]::UTF8.GetBytes($fingerprintInput)
        $fingerprintHash = [BitConverter]::ToString($sha.ComputeHash($fingerprintBytes)).Replace('-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
    $configurationHashes = [ordered]@{}
    foreach ($relativePath in @(
        'docker-compose.yml',
        'docs/performance/docker-compose.load-balancer.yml',
        'docs/performance/docker-compose.load-balancer-single.yml',
        'infra/load-balancer/haproxy.cfg',
        'gateway/tests/load-balancer-events.jmx'
    )) {
        $configurationPath = Join-Path $repoRoot $relativePath
        if (Test-Path $configurationPath) {
            $configurationHashes[$relativePath] = (Get-FileHash -Path $configurationPath -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    $manifest = [ordered]@{
        run_id = $RunId
        mode = $Mode
        recorded_at = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        git_commit = ((& git rev-parse HEAD) -join '')
        git_worktree_dirty = ($gitStatusLines.Count -gt 0)
        git_tracked_status_lines = $gitTrackedStatusLines
        git_status_and_tracked_diff_sha256 = $fingerprintHash
        git_status_hash_scope = 'SHA-256 over full porcelain status and tracked diff; full untracked path names are omitted from this manifest.'
        test_configuration_sha256 = $configurationHashes
        docker_client_and_engine = $dockerVersion
        docker_compose = $composeVersion
        postgres_runtime = $postgresVersion
        postgres_image = $postgresImage
        haproxy_runtime = $haproxyVersion
        haproxy_image = $haproxyImage
        jmeter_runtime = $jmeterVersion
        jmeter_image = $jmeterImage
        effective_container_resources = $resourceSnapshot
        html_report = "$RunId-html/index.html"
    }
    $manifest | ConvertTo-Json -Depth 4 | Set-Content -Path $manifestPath -Encoding utf8

    $python = Join-Path $repoRoot '.venv\Scripts\python.exe'
    if (-not (Test-Path $python)) { $python = 'python' }
    $summaryScript = Join-Path $PSScriptRoot 'summarize_load_balancer.py'
    & $python $summaryScript --jtl $jtlPath --jmeter-log $jmeterLog --haproxy-log $haproxyLog --output $summaryPath --mode $Mode
    if ($LASTEXITCODE -ne 0) { throw "Load Balancer acceptance criteria failed; review $summaryPath and the captured logs." }
}
finally {
    if ($restoreFiles) {
        $restoreArgs = @('compose') + $restoreFiles + @('up', '-d', '--build')
        $restoreLog = Join-Path $evidence "$RunId-compose-restore-two.log"
        $restoreExit = Invoke-DockerLogged -Arguments $restoreArgs -LogPath $restoreLog
        if ($restoreExit -ne 0) { throw "Could not restore the default two-instance stack; see $RunId-compose-restore-two.log" }
        $restoreContainers = @(
            'undesparche_events_1',
            'undesparche_events_2',
            'undesparche_events_lb',
            'undesparche_gateway',
            'undesparche_users_service',
            'undesparche_inventory_service'
        )
        $restoreDeadline = (Get-Date).AddMinutes(5)
        do {
            $restored = $true
            foreach ($container in $restoreContainers) {
                $state = & docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' $container 2>$null
                if ($LASTEXITCODE -ne 0 -or $state.Trim() -ne 'healthy') { $restored = $false; break }
            }
            if ($restored) {
                $workerState = & docker inspect --format '{{.State.Status}}' undesparche_events_worker 2>$null
                $restored = $LASTEXITCODE -eq 0 -and $workerState.Trim() -eq 'running'
            }
            if (-not $restored) { Start-Sleep -Seconds 5 }
        } while (-not $restored -and (Get-Date) -lt $restoreDeadline)
        if (-not $restored) { throw "Default two-instance stack did not become healthy after restoration; see $RunId-compose-restore-two.log" }
    }
    Pop-Location
}
