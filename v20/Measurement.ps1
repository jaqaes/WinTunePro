# AUDIT: F-01 - measurement around a profile apply: five readings before, five after, medians
# compared with a 5% threshold (CPU load in percentage points, free memory relative). The verdict
# is "helped", "no-difference" or "harmed" ("unknown" when the context changed or data is missing).
# The record is kept per v18 session in the user's state; "harmed" leads to the offer to undo.
# Loaded inside Engine.psm1.

function Get-Wtp20MeasureSamples {
    param([ValidateSet('before','after')][string]$Phase='before',[ValidateRange(1,20)][int]$Count=5,[int]$IntervalMs=1000,[scriptblock]$Reader)
    $out=New-Object System.Collections.Generic.List[object]
    $last=0L
    for ($i=0; $i -lt $Count; $i++) {
        if ($i) { Start-Sleep -Milliseconds $IntervalMs }
        $sample=if ($Reader) { & $Reader $Phase } else { Get-Wtp20PerformanceSample -Phase $Phase }
        # Every reading needs its own time stamp for the timeline comparison.
        if ([long]$sample.UtcMs -le $last) { $sample.UtcMs=$last+1 }
        $last=[long]$sample.UtcMs
        [void]$out.Add($sample)
    }
    return @($out.ToArray())
}

function Get-Wtp20MeasurementVerdict {
    param([Parameter(Mandatory=$true)][object[]]$Before,[Parameter(Mandatory=$true)][object[]]$After,[double]$Threshold=5)
    if ($Before.Count -lt 5 -or $After.Count -lt 5) { throw 'measurement_short' }
    $timeline=$null
    try { $timeline=Compare-Wtp20TimelinePhases -Samples (@($Before)+@($After)) } catch { $timeline=$null }
    $first=$Before[0]
    # The profile may switch the power plan on purpose, so only the build, the drivers and the
    # installed memory have to stay the same.
    $context=!@(@($Before)+@($After) | Where-Object {
        [string]$_.Build -ne [string]$first.Build -or (@($_.Drivers) -join '|') -ne (@($first.Drivers) -join '|') -or [string]$_.MemoryTotalGB -ne [string]$first.MemoryTotalGB
    }).Count
    $values={ param($Rows,$Name) @(foreach ($row in $Rows) { if ($row.PSObject.Properties[$Name] -and $null -ne $row.$Name) { [double]$row.$Name } }) }
    $metrics=New-Object System.Collections.Generic.List[object]
    foreach ($spec in @(@{Name='CpuLoad';Unit='pp';LowerIsBetter=$true},@{Name='MemoryFreeGB';Unit='%';LowerIsBetter=$false})) {
        $left=@(& $values $Before $spec.Name)
        $right=@(& $values $After $spec.Name)
        if ($left.Count -lt 5 -or $right.Count -lt 5) { continue }
        $b=Get-Wtp20Median $left
        $a=Get-Wtp20Median $right
        $change=if ($spec.Unit -eq 'pp') { $a-$b } elseif ($b -gt 0) { 100*($a-$b)/$b } else { 0 }
        $direction=if ([Math]::Abs($change) -le $Threshold) { 'no-difference' }
            elseif (($change -lt 0) -eq $spec.LowerIsBetter) { 'helped' } else { 'harmed' }
        [void]$metrics.Add([pscustomobject]@{Name=$spec.Name;Before=[Math]::Round($b,2);After=[Math]::Round($a,2);Change=[Math]::Round($change,1);Unit=$spec.Unit;Direction=$direction})
    }
    $directions=@($metrics | ForEach-Object Direction)
    $verdict=if (!$context -or !$directions.Count) { 'unknown' }
        elseif ('harmed' -in $directions -and 'helped' -in $directions) { 'no-difference' }
        elseif ('harmed' -in $directions) { 'harmed' }
        elseif ('helped' -in $directions) { 'helped' }
        else { 'no-difference' }
    [pscustomobject]@{SchemaVersion='wtp20.measurement/1';Verdict=$verdict;Mixed=('harmed' -in $directions -and 'helped' -in $directions)
        ContextMatches=[bool]$context;Threshold=$Threshold;Metrics=@($metrics.ToArray());Timeline=$timeline
        BeforeCount=$Before.Count;AfterCount=$After.Count;MeasuredAt=[DateTimeOffset]::UtcNow.ToString('o')}
}

function Get-Wtp20MeasurementPath([string]$SessionId) {
    if ($SessionId -notmatch '\A[A-Za-z0-9][A-Za-z0-9_.-]{0,127}\z') { throw 'invalid_session_id' }
    Get-Wtp20StatePath ('measurements\'+$SessionId+'.json')
}

function Save-Wtp20Measurement {
    param([Parameter(Mandatory=$true)][string]$SessionId,[Parameter(Mandatory=$true)]$Measurement)
    $record=[ordered]@{SchemaVersion='wtp20.session-measurement/1';SessionId=$SessionId;Measurement=$Measurement}
    Write-Wtp20Json (Get-Wtp20MeasurementPath $SessionId) $record
    return (Get-Wtp20MeasurementPath $SessionId)
}

function Get-Wtp20Measurement([string]$SessionId) {
    $path=Get-Wtp20MeasurementPath $SessionId
    if (![IO.File]::Exists($path)) { return $null }
    (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json).Measurement
}

function Invoke-Wtp20MeasuredApply {
    # The apply itself is unchanged; a failed measurement never turns a finished apply into an error.
    param([Parameter(Mandatory=$true)][scriptblock]$Apply,[scriptblock]$Reader,[int]$SettleSeconds=5,[int]$IntervalMs=1000,[string[]]$ActionIds=@())
    $before=$null
    try { $before=@(Get-Wtp20MeasureSamples -Phase before -Reader $Reader -IntervalMs $IntervalMs) } catch { $before=$null }
    $result=& $Apply
    if (!$result) { return $result }
    $applied=$result.PSObject.Properties['Outcome'] -and [string]$result.Outcome -eq 'Applied' -and $result.PSObject.Properties['SessionId'] -and $result.SessionId
    if (!$applied) { return $result }
    try {
        if (!$before) { throw 'measurement_short' }
        if ($SettleSeconds -gt 0) { Start-Sleep -Seconds $SettleSeconds }
        $after=@(Get-Wtp20MeasureSamples -Phase after -Reader $Reader -IntervalMs $IntervalMs)
        $measurement=Get-Wtp20MeasurementVerdict -Before $before -After $after
        $measurement | Add-Member -NotePropertyName Actions -NotePropertyValue @($ActionIds)
        $measurement | Add-Member -NotePropertyName ExperimentId -NotePropertyValue ([guid]::NewGuid().ToString('N'))
        $measurement | Add-Member -NotePropertyName Samples -NotePropertyValue (@($before)+@($after))
        $path=Save-Wtp20Measurement -SessionId ([string]$result.SessionId) -Measurement $measurement
        $result | Add-Member -NotePropertyName Measurement -NotePropertyValue $measurement -Force
        $result | Add-Member -NotePropertyName MeasurementPath -NotePropertyValue $path -Force
    } catch {
        $result | Add-Member -NotePropertyName MeasurementError -NotePropertyValue $_.Exception.Message -Force
    }
    return $result
}
