param(
    [string]$Namespace = "default"
)

$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..")
Set-Location $root

$evidenceDir = Join-Path $root "docs/lab6-reliability/evidence"
New-Item -ItemType Directory -Force -Path $evidenceDir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logFile = Join-Path $evidenceDir "run-$stamp.txt"

function Invoke-KubectlCapture {
    param([string[]]$Arguments)

    $output = & kubectl @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    foreach ($line in $output) {
        Write-Host $line
    }
    if ($exitCode -ne 0) {
        throw "kubectl $($Arguments -join ' ') failed with exit code $exitCode."
    }
    return ($output -join [Environment]::NewLine)
}

Start-Transcript -Path $logFile -Force | Out-Null
try {
    "Lab 6 Part A raw evidence"
    "timestamp=$((Get-Date).ToString('o'))"
    "context=$(Invoke-KubectlCapture -Arguments @('config', 'current-context'))"
    $null = Invoke-KubectlCapture -Arguments @('get', 'nodes', '-o', 'wide')
    $null = Invoke-KubectlCapture -Arguments @('cluster-info')

    $gatewayPodNames = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'pods', '-l', 'app=pantech-api-gateway', '-o', 'jsonpath={.items[*].metadata.name}')
    $gatewayPods = @(($gatewayPodNames -split '\s+') | Where-Object { $_ })
    if ($gatewayPods.Count -ne 2) {
        throw "Expected 2 Gateway Pods before testing; found $($gatewayPods.Count)."
    }

    $deployment = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'deployment', 'pantech-api-gateway', '-o', 'jsonpath={.status.availableReplicas}')
    if ([int]$deployment -ne 2) {
        throw "Expected 2 available Gateway replicas before testing; found $deployment."
    }

    $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'deployment,replicaset,pods,services,endpointslices', '-o', 'wide')
    $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'endpointslice', '-l', 'kubernetes.io/service-name=pantech-api-gateway', '-o', 'yaml')

    $redisPod = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'pods', '-l', 'app=pantech-redis', '-o', 'jsonpath={.items[0].metadata.name}')
    foreach ($path in @("/health", "/ready")) {
        $response = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'exec', $redisPod, '--', 'wget', '-q', '-O-', '-T', '2', "http://pantech-api-gateway$path")
        "internal GET $path via ClusterIP => $response"
    }

    "Request distribution sample through ClusterIP"
    foreach ($index in 1..24) {
        $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'exec', $redisPod, '--', 'wget', '-q', '-O', '/dev/null', '-T', '2', 'http://pantech-api-gateway/health')
        "request=$index result=200"
    }

    foreach ($pod in $gatewayPods) {
        $podLogs = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'logs', $pod)
        $requests = @(($podLogs -split [Environment]::NewLine) | Where-Object { $_ -match '"path":"/health"' }).Count
        "$pod health_request_log_count=$requests"
        if ($requests -eq 0) {
            throw "No health requests reached Gateway Pod $pod."
        }
    }

    $victim = $gatewayPods[0]
    $deleteAcceptedAt = Get-Date
    "delete_requested_at=$($deleteAcceptedAt.ToString('o')) victim=$victim"
    $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'delete', 'pod', $victim, '--wait=false')

    $successfulProbes = 0
    $failedProbes = 0
    $recoveredAt = $null
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline) {
        $probeOutput = & kubectl -n $Namespace exec $redisPod -- wget -q -O /dev/null -T 2 http://pantech-api-gateway/health 2>&1
        $probeExitCode = $LASTEXITCODE
        foreach ($line in $probeOutput) {
            Write-Host $line
        }
        if ($probeExitCode -eq 0) {
            $successfulProbes++
            "probe_at=$((Get-Date).ToString('o')) result=200"
        } else {
            $failedProbes++
            "probe_at=$((Get-Date).ToString('o')) result=FAIL"
        }

        $available = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'deployment', 'pantech-api-gateway', '-o', 'jsonpath={.status.availableReplicas}')
        $currentPodNames = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'pods', '-l', 'app=pantech-api-gateway', '-o', 'jsonpath={.items[*].metadata.name}')
        $currentPods = @(($currentPodNames -split '\s+') | Where-Object { $_ })
        if ([int]$available -eq 2 -and $currentPods.Count -eq 2 -and $currentPods -notcontains $victim) {
            $recoveredAt = Get-Date
            break
        }
        Start-Sleep -Milliseconds 300
    }

    if (-not $recoveredAt) {
        $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'pods', '-l', 'app=pantech-api-gateway', '-o', 'wide')
        throw "Deployment did not recover to two Ready replicas within 90 seconds."
    }

    "recovered_at=$($recoveredAt.ToString('o'))"
    "recovery_seconds=$([math]::Round(($recoveredAt - $deleteAcceptedAt).TotalSeconds, 2))"
    "service_probes_success=$successfulProbes service_probes_failed=$failedProbes"
    $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'deployment,replicaset,pods,endpointslices', '-o', 'wide')

    foreach ($replicas in @(4, 2)) {
        $scaleStartedAt = Get-Date
        "scale_start=$($scaleStartedAt.ToString('o')) replicas=$replicas"
        $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'scale', 'deployment/pantech-api-gateway', "--replicas=$replicas")
        $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'rollout', 'status', 'deployment/pantech-api-gateway', '--timeout=120s')
        $scaleReadyAt = Get-Date
        "scale_ready_at=$($scaleReadyAt.ToString('o')) replicas=$replicas elapsed_seconds=$([math]::Round(($scaleReadyAt - $scaleStartedAt).TotalSeconds, 2))"
        $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'deployment,pods', '-l', 'app=pantech-api-gateway', '-o', 'wide')
    }

    $cleanupDeadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $cleanupDeadline) {
        $podPhasesText = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'pods', '-l', 'app=pantech-api-gateway', '-o', 'jsonpath={.items[*].status.phase}')
        $podPhases = @(($podPhasesText -split '\s+') | Where-Object { $_ })
        if ($podPhases.Count -eq 2 -and @($podPhases | Where-Object { $_ -eq 'Running' }).Count -eq 2) {
            "scale_down_cleanup=2 Running Pods"
            break
        }
        Start-Sleep -Milliseconds 500
    }

    if ($podPhases.Count -ne 2 -or @($podPhases | Where-Object { $_ -eq 'Running' }).Count -ne 2) {
        throw "Surplus Gateway Pods did not terminate after scaling back to two."
    }

    $null = Invoke-KubectlCapture -Arguments @('-n', $Namespace, 'get', 'deployment,replicaset,pods,services,endpointslices', '-o', 'wide')
    "raw_evidence_file=$logFile"
} finally {
    Stop-Transcript | Out-Null
}
