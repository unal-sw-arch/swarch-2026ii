param(
    [string]$Levels = '1,10,15,20,30,50',
    [int]$Repetitions = 3,
    [int]$StartRepetition = 1,
    [int]$DurationSeconds = 50,
    [int]$RampSeconds = 10,
    [int]$StabilizationSeconds = 10,
    [int]$PostDelayMs = 950,
    [string]$RunTag = 'fixture-v2',
    [string[]]$Variants = @('baseline', 'active'),
    [string]$GeneratorCpu = '2',
    [string]$GeneratorMemory = '2g',
    [int]$JmeterXmxMb = 1024,
    [switch]$RateProfile
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$evidence = Join-Path $PSScriptRoot 'evidence'
$compose = @('-p', 'throttle_lab', '-f', (Join-Path $root 'docker-compose.yml'), '-f', (Join-Path $PSScriptRoot 'docker-compose.lab5.yml'))
if ($RateProfile) { $compose += @('-f', (Join-Path $PSScriptRoot 'docker-compose.lab5-rate.yml')) }
$null = New-Item -ItemType Directory -Force -Path $evidence

function Invoke-Compose([string[]]$ArgsList) {
    & docker compose @compose @ArgsList
    if ($LASTEXITCODE -ne 0) { throw "docker compose failed ($LASTEXITCODE): $ArgsList" }
}

function Set-Variant([string]$Variant) {
    $enabled = if ($Variant -eq 'active') { 'true' } else { 'false' }
    $env:SUBSCRIPTION_THROTTLE_ENABLED = $enabled
    try { Invoke-Compose @('up', '-d', '--no-deps', '--force-recreate', 'gateway') }
    finally { Remove-Item Env:\SUBSCRIPTION_THROTTLE_ENABLED -ErrorAction SilentlyContinue }
    for ($i = 0; $i -lt 45; $i++) {
        $health = & docker inspect --format '{{.State.Health.Status}}' throttle_lab-gateway-1
        if ($health -eq 'healthy') { return }
        Start-Sleep -Seconds 2
    }
    throw "Gateway did not become healthy for $Variant"
}

function Wait-QueueEmpty {
    for ($i = 0; $i -lt 45; $i++) {
        $python = "import base64,json,urllib.request; r=urllib.request.Request('http://rabbitmq:15672/api/queues/%2F/notifications.email',headers={'Authorization':'Basic '+base64.b64encode(b'undesparche:undesparche').decode()}); print(json.load(urllib.request.urlopen(r,timeout=5))['messages'])"
        $q = & docker exec throttle_lab-notifications_service-1 python -c $python 2>$null
        if ($LASTEXITCODE -eq 0 -and [int]($q | Select-Object -Last 1) -eq 0) { return }
        Start-Sleep -Seconds 2
    }
    throw 'Notification queue did not drain before the next run'
}

$profile = if ($RateProfile) { 'target-30-post-s' } else { 'concurrency-sweep' }
$parsedLevels = @($Levels -split ',' | ForEach-Object { [int]$_.Trim() })
if (@($parsedLevels | Where-Object { $_ -le 0 -or $_ -gt 500 }).Count -gt 0) { throw 'POST thread levels must be between 1 and 500.' }
$runLevels = if ($RateProfile) { @(60) } else { $parsedLevels }
if (@($Variants | Where-Object { $_ -notin @('baseline', 'active') }).Count -gt 0 -or $Variants.Count -eq 0) { throw 'Variants must contain baseline and/or active.' }
Write-Host "Selected POST thread levels: $($runLevels -join ',')"
Write-Host "Selected variants: $($Variants -join ',')"
$jmxName = if ($RateProfile) { 'subscriptions-rate.jmx' } else { 'subscriptions-load.jmx' }
if ($RateProfile) {
    Invoke-Compose @('up', '-d', '--no-deps', '--force-recreate', 'events') | Out-Null
} else {
    # Restore the concurrency profile's fixed one-CPU Events budget after a rate-profile run.
    Invoke-Compose @('up', '-d', '--no-deps', '--force-recreate', 'events') | Out-Null
}
$summary = [System.Collections.Generic.List[object]]::new()
$summaryPath = Join-Path $evidence 'sweep-summary.csv'
if (Test-Path $summaryPath) {
    foreach ($existing in (Import-Csv $summaryPath)) {
        if (-not $existing.PSObject.Properties['profile']) { $existing | Add-Member -NotePropertyName profile -NotePropertyValue 'concurrency-sweep' }
        if (-not $existing.PSObject.Properties['target_posts_per_second']) { $existing | Add-Member -NotePropertyName target_posts_per_second -NotePropertyValue '' }
        if (-not $existing.PSObject.Properties['eventsdb_subscriptions']) { $existing | Add-Member -NotePropertyName eventsdb_subscriptions -NotePropertyValue '' }
        if (-not $existing.PSObject.Properties['dry_run_confirmations']) { $existing | Add-Member -NotePropertyName dry_run_confirmations -NotePropertyValue '' }
        if (-not $existing.PSObject.Properties['end_to_end_reconciled']) { $existing | Add-Member -NotePropertyName end_to_end_reconciled -NotePropertyValue 'not-captured' }
        $summary.Add($existing)
    }
}
$limitReached = $false

foreach ($level in $runLevels) {
    if ($limitReached) { break }
    for ($rep = $StartRepetition; $rep -le $Repetitions; $rep++) {
        foreach ($variant in $Variants) {
            if ($limitReached) { break }
            Set-Variant $variant
            Wait-QueueEmpty
            # Restore the same published, currently active event before every run.
            # The original fixture had a short fixed time range and became FIN during the sweep.
            Invoke-Compose @('exec', '-T', 'events', 'python', 'manage.py', 'shell', '-c', 'from datetime import timedelta; from django.utils import timezone; from events.models import Event, Subscription; e=Event.objects.get(pk=1); Subscription.objects.filter(event=e).delete(); now=timezone.now(); Event.objects.filter(pk=e.pk).update(published=True, status=Event.Status.ECU, datetime_start=now-timedelta(minutes=5), datetime_end=now+timedelta(days=1))') | Out-Null
            $runId = if ($RateProfile) { '{0}-target-30rps-r{1}-{2}' -f $variant, $rep, $RunTag } else { '{0}-threads-{1}-r{2}-{3}' -f $variant, $level, $rep, $RunTag }
            $jtl = Join-Path $evidence ($runId + '.jtl')
            $html = Join-Path $evidence ($runId + '-html')
            if (Test-Path $jtl) { throw "Refusing to overwrite $jtl" }
            if (Test-Path $html) { throw "Refusing to overwrite $html" }
            $generator = 'jmeter-' + $runId
            $resourceFile = Join-Path $evidence ($runId + '-resources.csv')
            $composeLog = Join-Path $evidence ($runId + '-services.log')
            $consoleFile = Join-Path $evidence ($runId + '-jmeter.log')
            $manifestFile = Join-Path $evidence ($runId + '-manifest.json')
            $beforeRestarts = (& docker inspect --format '{{.RestartCount}}' throttle_lab-gateway-1).Trim()
            $startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            $manifest = [ordered]@{
                run_id = $runId; run_set = $RunTag; variant = $variant; baseline_reconstructed = ($variant -eq 'baseline')
                throttle_enabled = ($variant -eq 'active'); rate_limit = 15
                profile = $profile; post_rate_target_per_second = if($RateProfile){30}else{$null}
                post_threads = $level; get_threads = 1; ramp_seconds = $RampSeconds
                stabilization_seconds = $StabilizationSeconds; stable_window_seconds = 30
                duration_seconds = $DurationSeconds; post_delay_ms = if($RateProfile){$null}else{$PostDelayMs}
                jmeter_version = '5.5'; generator = "Docker container, $GeneratorCpu CPU, $GeneratorMemory limit, $($JmeterXmxMb/1024) GiB heap"
                gateway_started_epoch_ms = $startedAt; reference_window_start_epoch_ms = $startedAt + (($RampSeconds + $StabilizationSeconds) * 1000)
                reference_window_end_epoch_ms = $startedAt + ($DurationSeconds * 1000)
                compose_project = 'throttle_lab'; gateway_cpu_limit = '1.0'; gateway_memory_limit = '512M'; events_cpu_limit = if($RateProfile){'2.0'}else{'1.0'}
                event_id = 1; email_prefix = $runId; emails = 'unique synthetic example.com per POST'
            }
            $manifest | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 $manifestFile

            $monitor = Start-Job -ArgumentList $resourceFile, $generator -ScriptBlock {
                param($outputPath, $generatorName)
                'utc,name,cpu,memory' | Set-Content -Encoding utf8 $outputPath
                $watchNames = @('throttle_lab-gateway-1','throttle_lab-events-1','throttle_lab-db-1','throttle_lab-notifications_service-1','throttle_lab-rabbitmq-1',$generatorName)
                for ($i = 0; $i -lt 15; $i++) {
                    $now = [DateTimeOffset]::UtcNow.ToString('o')
                    $stats = & docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' 2>$null
                    foreach ($line in $stats) {
                        $name = ($line -split ',')[0]
                        if ($watchNames -contains $name) { "$now,$line" | Add-Content -Encoding utf8 $outputPath }
                    }
                    Start-Sleep -Seconds 3
                }
            }
            $queueFile = Join-Path $evidence ($runId + '-queue.csv')
            $queueMonitor = Start-Job -ArgumentList $queueFile -ScriptBlock {
                param($outputPath)
                $python = "import base64,json,time,urllib.request,datetime; print('utc,messages',flush=True); req=urllib.request.Request('http://rabbitmq:15672/api/queues/%2F/notifications.email',headers={'Authorization':'Basic '+base64.b64encode(b'undesparche:undesparche').decode()}); [print(datetime.datetime.now(datetime.timezone.utc).isoformat()+','+str(json.load(urllib.request.urlopen(req,timeout=3))['messages']),flush=True) or time.sleep(3) for _ in range(15)]"
                'utc,messages' | Set-Content -Encoding utf8 $outputPath
                & docker exec throttle_lab-notifications_service-1 python -u -c $python 2>$null | Add-Content -Encoding utf8 $outputPath
            }

            Write-Host "Starting $runId at epoch $startedAt"
            $jmeterArgs = @('run','--rm','--name',$generator,'--network','throttle_lab_backend',("--cpus=$GeneratorCpu"),("--memory=$GeneratorMemory"),'-e','JVM_XMS=256','-e',("JVM_XMX=$JmeterXmxMb"),'-e','JVM_XMN=128','-v',("${root}\gateway\tests:/tests:ro"),'-v',("${evidence}:/work"),'justb4/jmeter:5.5','-n','-t',("/tests/$jmxName"),'-JHOST=gateway','-JPORT=8000','-JEVENT_ID=1',("-JTHREADS=$level"),("-JRAMP_SECONDS=$RampSeconds"),("-JDURATION_SECONDS=$DurationSeconds"),("-JPOST_DELAY_MS=$PostDelayMs"),("-JEMAIL_PREFIX=$runId"),("-JRESULTS_FILE=/work/$runId.jtl"))
            $oldPreference = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            & docker @jmeterArgs 2>&1 | Out-File -FilePath $consoleFile -Encoding utf8
            $jmeterExit = $LASTEXITCODE
            $ErrorActionPreference = $oldPreference
            Receive-Job $monitor -Wait -AutoRemoveJob | Out-Null
            Receive-Job $queueMonitor -Wait -AutoRemoveJob | Out-Null
            & docker compose @compose logs --no-color --since 2m gateway events notifications_service rabbitmq *> $composeLog

            if ($jmeterExit -ne 0 -or -not (Test-Path $jtl)) { throw "JMeter failed for $runId (exit $jmeterExit); see $consoleFile" }
            $jmeterOutput = Get-Content $consoleFile -Raw
            $startMatch = [regex]::Match($jmeterOutput, 'Starting standalone test.*\((\d{13})\)')
            if (-not $startMatch.Success) { throw "Cannot parse JMeter start timestamp for $runId" }
            $testStart = [long]$startMatch.Groups[1].Value
            $manifest.jmeter_test_start_epoch_ms = $testStart
            $manifest.reference_window_start_epoch_ms = $testStart + (($RampSeconds + $StabilizationSeconds) * 1000)
            $manifest.reference_window_end_epoch_ms = $testStart + ($DurationSeconds * 1000)
            $manifest | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 $manifestFile
            $htmlArgs = @('run','--rm',("--cpus=$GeneratorCpu"),("--memory=$GeneratorMemory"),'-e','JVM_XMS=256','-e',("JVM_XMX=$JmeterXmxMb"),'-e','JVM_XMN=128','-v',("${evidence}:/work"),'justb4/jmeter:5.5','-g',("/work/$runId.jtl"),'-o',("/work/$runId-html"))
            $oldPreference = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            & docker @htmlArgs 2>&1 | Out-File -FilePath (Join-Path $evidence ($runId + '-report.log')) -Encoding utf8
            $reportExit = $LASTEXITCODE
            $ErrorActionPreference = $oldPreference
            if ($reportExit -ne 0) { throw "JMeter HTML report failed for $runId" }

            $rows = Import-Csv $jtl
            $fullPost = @($rows | Where-Object label -eq 'POST subscribe')
            $full201 = @($fullPost | Where-Object responseCode -eq '201')
            $fullValid429 = @($fullPost | Where-Object { $_.responseCode -eq '429' -and $_.success -eq 'true' })
            $winStart = $testStart + (($RampSeconds + $StabilizationSeconds) * 1000)
            $winEnd = $testStart + ($DurationSeconds * 1000)
            $inWindow = @($rows | Where-Object { [long]$_.timeStamp -ge $winStart -and [long]$_.timeStamp -lt $winEnd })
            $post = @($inWindow | Where-Object label -eq 'POST subscribe')
            $gets = @($inWindow | Where-Object label -eq 'GET events')
            $ok201 = @($post | Where-Object responseCode -eq '201')
            $valid429 = @($post | Where-Object { $_.responseCode -eq '429' -and $_.success -eq 'true' })
            $unexpected = @($post | Where-Object { $_.responseCode -ne '201' -and -not ($variant -eq 'active' -and $_.responseCode -eq '429' -and $_.success -eq 'true') })
            $allElapsed = @($post | ForEach-Object { [double]$_.elapsed } | Sort-Object)
            $admittedElapsed = @($ok201 | ForEach-Object { [double]$_.elapsed } | Sort-Object)
            $rejectElapsed = @($valid429 | ForEach-Object { [double]$_.elapsed } | Sort-Object)
            $getFail = @($gets | Where-Object responseCode -ne '200')
            $rate = if ($post.Count) { [math]::Round($post.Count / 30.0, 3) } else { 0 }
            $perSecond = for ($second = 0; $second -lt 30; $second++) {
                $from = $winStart + ($second * 1000)
                $until = $from + 1000
                $perSecRows = @($post | Where-Object { [long]$_.timeStamp -ge $from -and [long]$_.timeStamp -lt $until })
                $perSec201 = @($perSecRows | Where-Object responseCode -eq '201')
                $perSec429 = @($perSecRows | Where-Object responseCode -eq '429')
                [pscustomobject]@{ second=$second+1; attempts=$perSecRows.Count; admitted_201=$perSec201.Count; rejected_429=$perSec429.Count; unexpected=@($perSecRows|Where-Object { $_.responseCode -ne '201' -and -not ($variant -eq 'active' -and $_.responseCode -eq '429' -and $_.success -eq 'true') }).Count }
            }
            $perSecond | Export-Csv (Join-Path $evidence ($runId + '-per-second.csv')) -NoTypeInformation -Encoding utf8
            $dbOutput = & docker compose @compose exec -T events python manage.py shell -c 'from events.models import Subscription; print(Subscription.objects.filter(event_id=1).count())'
            $dbCount = [int]($dbOutput | Select-Object -Last 1)
            $dryRunCount = @(Get-Content $composeLog | Select-String -SimpleMatch $runId).Count
            $manifest.eventsdb_subscriptions = $dbCount
            $manifest.dry_run_confirmations = $dryRunCount
            $manifest.jmeter_full_post_attempts = $fullPost.Count
            $manifest.jmeter_full_201 = $full201.Count
            $manifest.jmeter_full_valid_429 = $fullValid429.Count
            $manifest.end_to_end_reconciled = ($dbCount -eq $full201.Count -and $dryRunCount -eq $full201.Count)
            $manifest | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 $manifestFile
            $summaryRow = [pscustomobject]@{
                run_id=$runId; profile=$profile; target_posts_per_second=if($RateProfile){30}else{$null}; variant=$variant; post_threads=$level; ramp_seconds=$RampSeconds; stable_seconds=30; repetition=$rep
                attempts=$post.Count; attempts_per_second=$rate; admitted_201=$ok201.Count; admitted_201_per_second=[math]::Round($ok201.Count/30.0,3)
                rejected_429=$valid429.Count; rejected_percent=if($post.Count){[math]::Round(100*$valid429.Count/$post.Count,2)}else{0}
                unexpected_post=$unexpected.Count; unexpected_percent=if($post.Count){[math]::Round(100*$unexpected.Count/$post.Count,2)}else{0}
                mean_post_ms=if($allElapsed.Count){[math]::Round(($allElapsed|Measure-Object -Average).Average,2)}else{$null}
                p95_post_ms=if($allElapsed.Count){$allElapsed[[math]::Ceiling(.95*$allElapsed.Count)-1]}else{$null}
                p95_201_ms=if($admittedElapsed.Count){$admittedElapsed[[math]::Ceiling(.95*$admittedElapsed.Count)-1]}else{$null}
                p95_429_ms=if($rejectElapsed.Count){$rejectElapsed[[math]::Ceiling(.95*$rejectElapsed.Count)-1]}else{$null}
                get_samples=$gets.Count; get_200=$gets.Count-$getFail.Count; get_failed=$getFail.Count
                get_200_percent=if($gets.Count){[math]::Round(100*($gets.Count-$getFail.Count)/$gets.Count,2)}else{0}
                jmeter_exit=$jmeterExit; jtl=$runId+'.jtl'; html=$runId+'-html/index.html'; baseline_reconstructed=($variant -eq 'baseline')
                eventsdb_subscriptions=$dbCount; dry_run_confirmations=$dryRunCount
                jmeter_full_post_attempts=$fullPost.Count; jmeter_full_201=$full201.Count; jmeter_full_valid_429=$fullValid429.Count
                end_to_end_reconciled=($dbCount -eq $full201.Count -and $dryRunCount -eq $full201.Count)
            }
            $summary.Add($summaryRow)
            $summary | Export-Csv (Join-Path $evidence 'sweep-summary.csv') -NoTypeInformation -Encoding utf8
            Write-Host ("Finished ${runId}: attempts={1}, 201={2}, 429={3}, unexpected={4}, GET failures={5}" -f $runId,$post.Count,$ok201.Count,$valid429.Count,$unexpected.Count,$getFail.Count)

            $afterRestarts = (& docker inspect --format '{{.RestartCount}}' throttle_lab-gateway-1).Trim()
            $resourceLimited = $false
            $resourceSamples = Import-Csv $resourceFile
            $hotCpu = @($resourceSamples | Where-Object { $_.name -ne 'queue' -and $_.cpu -match '^([\d.]+)%$' -and [double]$Matches[1] -ge 95 })
            if (@($hotCpu | Group-Object name | Where-Object Count -ge 3).Count -gt 0) { $resourceLimited = $true }
            foreach ($sample in $resourceSamples) {
                if ($sample.memory -match '^([\d.]+)(MiB|GiB)\s*/\s*([\d.]+)(MiB|GiB)$') {
                    $used = [double]$Matches[1] * $(if ($Matches[2] -eq 'GiB') {1024} else {1})
                    $limit = [double]$Matches[3] * $(if ($Matches[4] -eq 'GiB') {1024} else {1})
                    if ($limit -gt 0 -and 100 * $used / $limit -ge 90) { $resourceLimited = $true }
                }
            }
            if ($afterRestarts -ne $beforeRestarts -or $getFail.Count -ge 3 -or $resourceLimited) {
                Write-Warning "Stopping level escalation after ${runId}: gateway restart, sustained GET failures, or resource limit reached."
                $limitReached = $true
            }
            Wait-QueueEmpty
        }
    }
}

Write-Host "Sweep complete or safely stopped; summary: $(Join-Path $evidence 'sweep-summary.csv')"
