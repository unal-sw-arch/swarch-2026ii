param(
    [int]$DurationSeconds = 120,
    [int]$IntervalMilliseconds = 1000,
    [string]$OutputPath
)

$ErrorActionPreference = "Stop"

if ($DurationSeconds -lt 1) {
    throw "DurationSeconds must be greater than zero."
}
if ($IntervalMilliseconds -lt 100) {
    throw "IntervalMilliseconds must be at least 100."
}

if (-not $OutputPath) {
    $evidenceDirectory = Join-Path $PSScriptRoot "evidence"
    New-Item -ItemType Directory -Path $evidenceDirectory -Force | Out-Null
    $OutputPath = Join-Path $evidenceDirectory ("gateway-probe-" + (Get-Date -Format "yyyyMMdd-HHmmss-fff") + ".csv")
}
else {
    $parentDirectory = Split-Path -Parent $OutputPath
    if ($parentDirectory -and -not (Test-Path $parentDirectory)) {
        New-Item -ItemType Directory -Path $parentDirectory -Force | Out-Null
    }
}

$probeName = "pilosia-gateway-probe-" + (Get-Date -Format "yyyyMMddHHmmssfff")
$probeCreated = $false

try {
    & kubectl run $probeName --image=pilosia/api-gateway:lab6 --image-pull-policy=IfNotPresent --restart=Never --command -- sh -c "sleep 3600"
    if ($LASTEXITCODE -ne 0) {
        throw "Could not create the in-cluster probe Pod."
    }
    $probeCreated = $true

    & kubectl wait --for=condition=Ready ("pod/" + $probeName) --timeout=45s
    if ($LASTEXITCODE -ne 0) {
        throw "The in-cluster probe Pod did not become ready."
    }

    $deadline = (Get-Date).AddSeconds($DurationSeconds)
    while ((Get-Date) -lt $deadline) {
        $startedAt = [DateTimeOffset]::Now.ToString("o")
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $status = "ERROR"
        $detail = ""

        $previousErrorActionPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            $probeOutput = & kubectl exec $probeName -- wget -S -O /dev/null -T 3 http://pilosia-gateway/api/courses 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        $timer.Stop()

        if ($exitCode -eq 0) {
            $status = "200"
        }
        $statusLine = $probeOutput | Select-String -Pattern 'HTTP/\d(?:\.\d)?\s+(\d{3})' | Select-Object -Last 1
        if ($statusLine -and $statusLine.Matches.Count -gt 0) {
            $status = $statusLine.Matches[0].Groups[1].Value
        }
        elseif ($exitCode -ne 0) {
            $detail = ($probeOutput | ForEach-Object { "$_" }) -join " "
        }

        $sample = [pscustomobject]@{
            timestamp = $startedAt
            status = $status
            elapsed_ms = $timer.ElapsedMilliseconds
            detail = $detail
        }

        if (Test-Path $OutputPath) {
            $sample | Export-Csv -Path $OutputPath -NoTypeInformation -Append
        }
        else {
            $sample | Export-Csv -Path $OutputPath -NoTypeInformation
        }

        Write-Output ("{0} status={1} elapsed_ms={2}" -f $startedAt, $status, $timer.ElapsedMilliseconds)
        $waitMilliseconds = [Math]::Max(0, $IntervalMilliseconds - [int]$timer.ElapsedMilliseconds)
        Start-Sleep -Milliseconds $waitMilliseconds
    }
}
finally {
    if ($probeCreated) {
        & kubectl delete pod $probeName --ignore-not-found=true --wait=true | Out-Null
    }
}

Write-Output ("Evidence saved to {0}" -f (Resolve-Path $OutputPath).Path)
