# AUDIT: L-01 L-02 - background and manual measurements share the saved format.
function Get-Wtp20PerformanceSample {
    param([switch]$Background,[ValidateSet('before','after')][string]$Phase='before',[hashtable]$Live)
    $power=Read-Wtp20PowerSample
    if ($Background) {
        if ($Live -and $Live['Paused']) { return [pscustomobject]@{Status='paused';Reason='minimized'} }
        if ($power.Source -ne 'ac') { return [pscustomobject]@{Status='paused';Reason=$power.Source} }
    }
    $build=Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber
    $hardware=if ($Live -and $Live['Hardware']) { $Live['Hardware'] } else { Get-Wtp20Hardware }
    $drivers=@($hardware.Gpus | ForEach-Object { "{0} {1}" -f $_.Name,$_.DriverVersion } | Sort-Object)
    $cpu=Get-Wtp20SamplerCpuAverage -Sync $Live
    if ($null -eq $cpu) { try { $cpu=(Read-Wtp20CpuSample).Load } catch { $cpu=$null } }
    $memory=Read-Wtp20MemorySample
    $temp=$null
    if ($Live -and $Live['GpuTempAt'] -and ([DateTime]::UtcNow.Ticks-[long]$Live['GpuTempAt']) -le [TimeSpan]::FromSeconds(15).Ticks) { $temp=$Live['GpuTemp'] }
    [pscustomobject]@{
        SchemaVersion='wtp20.performance-sample/1';Status='measured';UtcMs=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds();Phase=$Phase
        Build=$build;Drivers=$drivers;PowerGuid=$power.PlanGuid;PowerName=$power.PlanName
        MemoryFreeGB=$memory.FreeGb;MemoryTotalGB=$memory.TotalGb;CpuLoad=$cpu;GpuTempC=$temp
        Source='CIM and Windows power APIs';Workload='unspecified'
    }
}

function Get-Wtp20Timeline {
    $path=Get-Wtp20StatePath 'timeline.json'
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $timeline=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($timeline.SchemaVersion -ne 'wtp20.timeline/1') { throw 'timeline_invalid' }
    $timeline.Samples
}

function Add-Wtp20TimelineSample {
    param([Parameter(Mandatory=$true)][object[]]$Sample,[ValidateRange(1,90)][int]$Days=7,[switch]$Consent)
    if (!$Consent) { throw 'consent_required' }
    if (@($Sample | Where-Object { $_.SchemaVersion -ne 'wtp20.performance-sample/1' -or $_.Status -ne 'measured' }).Count) { throw 'timeline_sample_invalid' }
    $scope=Get-Wtp20PowerStore
    $scope.Lock+='.Timeline'
    Use-Wtp20PowerLock $scope {
        $cutoff=[DateTimeOffset]::UtcNow.AddDays(-$Days).ToUnixTimeMilliseconds()
        $samples=@(Get-Wtp20Timeline)+@($Sample)
        $kept=@($samples | Where-Object { $_ -and $_.UtcMs -ge $cutoff } |
            Sort-Object UtcMs -Descending | Select-Object -First 2000)
        Write-Wtp20Json (Get-Wtp20StatePath 'timeline.json') @{
            SchemaVersion='wtp20.timeline/1';RetentionDays=$Days;Samples=$kept
        }
        return [pscustomobject]@{Status='saved';Count=$kept.Count}
    }
}

function Get-Wtp20Median([double[]]$Values) {
    $sorted=@($Values | Sort-Object)
    $middle=[int][Math]::Floor($sorted.Count/2)
    if ($sorted.Count % 2 -eq 1) { return $sorted[$middle] }
    return (($sorted[$middle-1]+$sorted[$middle])/2)
}

function Compare-Wtp20PerformanceSample {
    # AUDIT: L-02 - compare at least five readings in each phase, within the same context.
    # Median absolute deviation and a small tolerance absorb normal sampling noise.
    param([Parameter(Mandatory=$true)][object[]]$Before,[Parameter(Mandatory=$true)][object[]]$After)
    $first=$Before[0]
    $all=@($Before)+@($After)
    if (@($all | Where-Object { !$_.PSObject.Properties['SchemaVersion'] -or $_.SchemaVersion -ne 'wtp20.performance-sample/1' }).Count) { throw 'timeline_sample_invalid' }
    $context=!@($all | Where-Object {
        $_.Build -ne $first.Build -or $_.PowerGuid -ne $first.PowerGuid -or
        ($_.Drivers -join '|') -ne ($first.Drivers -join '|') -or $_.MemoryTotalGB -ne $first.MemoryTotalGB
    }).Count
    $result=[pscustomobject]@{ContextMatches=$context;Conclusion='inconclusive';Workload='unspecified'
        BeforeCount=$Before.Count;AfterCount=$After.Count;DeltaCpu=$null;DeltaFreeMemoryGB=$null}
    if (!$context) { return $result }
    $directions=@(foreach ($metric in @('CpuLoad','MemoryFreeGB')) {
        $left=@(foreach ($sample in $Before) { if ($sample.PSObject.Properties[$metric] -and $null -ne $sample.$metric) { [double]$sample.$metric } })
        $right=@(foreach ($sample in $After) { if ($sample.PSObject.Properties[$metric] -and $null -ne $sample.$metric) { [double]$sample.$metric } })
        if (!$left.Count -or !$right.Count) { continue }
        $leftMedian=Get-Wtp20Median $left
        $rightMedian=Get-Wtp20Median $right
        $delta=$rightMedian-$leftMedian
        if ($metric -eq 'CpuLoad') { $result.DeltaCpu=[Math]::Round($delta,1) }
        else { $result.DeltaFreeMemoryGB=[Math]::Round($delta,2) }
        if ($left.Count -lt 5 -or $right.Count -lt 5) { continue }
        $leftNoise=Get-Wtp20Median @($left | ForEach-Object { [Math]::Abs($_-$leftMedian) })
        $rightNoise=Get-Wtp20Median @($right | ForEach-Object { [Math]::Abs($_-$rightMedian) })
        $floor=if ($metric -eq 'CpuLoad') { 2.0 } else { 0.1 }
        if ([Math]::Abs($delta) -le [Math]::Max($floor,2*[Math]::Max($leftNoise,$rightNoise))) { 'unchanged' }
        elseif (($metric -eq 'CpuLoad' -and $delta -lt 0) -or ($metric -eq 'MemoryFreeGB' -and $delta -gt 0)) { 'better' }
        else { 'worse' }
    })
    if ('better' -in $directions -and 'worse' -in $directions) { $result.Conclusion='mixed' }
    elseif ('better' -in $directions) { $result.Conclusion='better' }
    elseif ('worse' -in $directions) { $result.Conclusion='worse' }
    elseif ($directions.Count) { $result.Conclusion='unchanged' }
    return $result
}

function Compare-Wtp20TimelinePhases {
    param([object[]]$Samples)
    $before=[Collections.Generic.List[object]]::new()
    $after=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[long]]::new()
    foreach ($sample in @($Samples | Sort-Object UtcMs -Descending)) {
        if (!$sample.PSObject.Properties['Phase'] -or !$seen.Add([long]$sample.UtcMs)) { continue }
        if (!$after.Count -and $sample.Phase -ne 'after') { throw 'timeline_mark_after' }
        if ($sample.Phase -eq 'after') {
            if ($before.Count) { break }
            $after.Add($sample)
        } elseif ($sample.Phase -eq 'before') { $before.Add($sample) }
    }
    if ($before.Count -lt 5 -or $after.Count -lt 5) { throw 'timeline_short' }
    Compare-Wtp20PerformanceSample -Before $before.ToArray() -After $after.ToArray()
}
