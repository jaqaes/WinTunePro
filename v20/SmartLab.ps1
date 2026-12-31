# AUDIT: U17-LAB - all metrics come from the sampler or measured frame intervals.
function Read-WtpLabSample {
    $values=[ordered]@{Cpu=$null;Gpu=$null;Ram=$null;Disk=$null;Power=$null;Plan=$null;GB=$null}
    try { $values.Cpu=(Read-Wtp20CpuSample).Load } catch {}
    try { $values.Gpu=(Read-Wtp20GpuSample).Load } catch {}
    try {
        $ram=Read-Wtp20MemorySample
        $values.Ram=100-$ram.FreePercent
        $values.GB=$ram.TotalGb
    } catch {}
    try { $values.Disk=(Read-Wtp20DiskSample).Active } catch {}
    try { $power=Read-Wtp20PowerSample; $values.Power=$power.Source; $values.Plan=$power.PlanName } catch {}
    [pscustomobject]$values
}
function Get-WtpLabAdvice($Sample,[ValidateSet('games','work','battery')]$Goal) {
    if ($Sample.Cpu -ge 85) { 'uCpu' }
    if ($Sample.Gpu -ge 90) { if ($Goal -eq 'games') {'uGpuGame'} else {'uGpu'} }
    if ($Sample.Ram -ge 85 -or ($Sample.GB -and $Sample.GB -le 8 -and $Sample.Ram -ge 75)) { 'uRam' }
    if ($Sample.Disk -ge 85) { 'uDisk' }
    if ($Sample.Power -eq 'battery' -or $Goal -eq 'battery') { 'uBattery' }
    if ($Goal -eq 'work' -and $Sample.Cpu -ge 65) { 'uWork' }
}
function Compare-WtpLabFrames($Left,$Right) {
    $good=$Left.PSObject.Properties['Application'] -and $Right.PSObject.Properties['Application'] -and
        ![string]::IsNullOrWhiteSpace([string]$Left.Application) -and $Left.Application -ieq $Right.Application -and
        $Left.Quality -eq 'usable' -and $Right.Quality -eq 'usable' -and $Left.Column -eq $Right.Column -and
        $Left.CsvSha256 -ne $Right.CsvSha256 -and $Left.CaptureSeconds -gt 0 -and
        [Math]::Abs($Right.CaptureSeconds/$Left.CaptureSeconds-1) -le 0.1
    $pos=0; $neg=0
    $rows=@(foreach ($key in @('AvgFps','OnePercentLow','PointOneLow','MedianMs','P95ms','P99ms')) {
        if ($Left.$key -le 0 -or $Right.$key -le 0) { $good=$false; continue }
        $delta=100*($Right.$key/$Left.$key-1)
        $gain=if ($key -like '*ms') { -$delta } else { $delta }
        if ($gain -gt 5) { $pos++ } elseif ($gain -lt -5) { $neg++ }
        [pscustomobject]@{Metric=$key;Before=$Left.$key;After=$Right.$key;Percent=[Math]::Round($delta,1)}
    })
    $verdict=if (!$good) {'measureUnknown'} elseif ($pos -and $neg) {'uMixed'} elseif ($pos) {'measureHelped'} elseif ($neg) {'measureHarmed'} else {'measureSame'}
    [pscustomobject]@{Verdict=$verdict;Metrics=$rows;Before=$Left;After=$Right}
}
function Invoke-WtpLab {
    param($Request,[string]$Language='pl',[string]$Root=(Get-Wtp20StatePath 'experiments'))
    $t=Get-Wtp20TextCatalog $Language
    $lines=New-Object 'Collections.Generic.List[string]'
    $id=[guid]::NewGuid().ToString('N')
    $record=[ordered]@{Id=$id;Date=[DateTimeOffset]::UtcNow.ToString('o');Kind=$Request.Kind;Session=$Request.Session;Goal=$Request.Goal}
    switch ($Request.Kind) {
        'sample' {
            $samples=@(1..3 | ForEach-Object { if ($_ -gt 1) { Start-Sleep -Milliseconds 500 }; Read-WtpLabSample })
            $median=$samples[-1].PSObject.Copy()
            foreach ($key in @('Cpu','Gpu','Ram','Disk')) {
                $values=@($samples | ForEach-Object { if ($null -ne $_.$key) { $_.$key } })
                $median.$key=if ($values.Count -ge 2) { Get-Wtp20Median $values } else { $null }
                $label=if ($key -eq 'Disk') { $t.uDrive } else { $key.ToUpperInvariant() }
                $lines.Add($label+' '+$(if ($null -eq $median.$key) {'—'} else { [string]$median.$key+'%' }))
            }
            $lines.Add(('{0} GB · {1} · {2}' -f $median.GB,$median.Power,$median.Plan))
            $advice=@(Get-WtpLabAdvice $median $Request.Goal)
            foreach ($key in $advice) { $lines.Add($t.$key) }
            if (!$advice.Count) { $lines.Add($t.uRepeat) }
            $record.Samples=$samples; $record.Reasons=$advice
        }
        'frames' {
            if (!$Request.Session -or !(Get-Wtp20Measurement $Request.Session)) { throw 'uNeedSession' }
            $l=Get-Wtp20FrameReport $Request.Before
            $r=Get-Wtp20FrameReport $Request.After
            $result=Compare-WtpLabFrames $l $r
            $record.Result=$result
            $key=$result.Verdict
            $lines.Add($t.$key)
            foreach ($row in $result.Metrics) {
                $lines.Add(('{0}   {1} → {2}   ({3}%)' -f $row.Metric,$row.Before,$row.After,$row.Percent))
            }
            if ($key -in @('measureHarmed','measureSame','uMixed')) { $lines.Add($t.uUndo) }
            if ($key -eq 'measureUnknown') { $lines.Add($t.uQuality) }
        }
        'history' {
            $paths=@($Root,(Get-Wtp20StatePath 'measurements'))
            foreach ($file in @(Get-ChildItem -LiteralPath $paths -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 100)) {
                try {
                    $row=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($row.PSObject.Properties['Measurement']) {
                        $m=$row.Measurement
                        $key=if (!$m.ContextMatches) {'measureUnknown'} elseif ($m.Mixed) {'uMixed'} elseif ($m.Verdict -eq 'harmed') {'measureHarmed'} elseif ($m.Verdict -eq 'helped') {'measureHelped'} elseif ($m.Verdict -eq 'no-difference') {'measureSame'} else {'measureUnknown'}
                        $actions=if ($m.PSObject.Properties['Actions']) { @($m.Actions) -join ', ' } else {''}
                        $lines.Add(('{0} · {1} · {2} {3}' -f $row.SessionId,$t.$key,$actions,($(if ($key -in @('measureHarmed','measureSame','uMixed')) {$t.uUndo}))))
                        foreach ($metric in $m.Metrics) { $lines.Add(('  {0}  {1} → {2}' -f $metric.Name,$metric.Before,$metric.After)) }
                    } elseif ($row.Kind -eq 'frames') {
                        $key=$row.Result.Verdict
                        $lines.Add(('{0} · {1} · {2} · FPS {3} → {4}' -f $row.Id,$row.Session,$t.$key,$row.Result.Before.AvgFps,$row.Result.After.AvgFps))
                    } elseif ($row.Kind -eq 'sample') {
                        $lines.Add(('{0} · {1} · {2}' -f $row.Date,$row.Id,$row.Goal))
                        foreach ($key in $row.Reasons) { $lines.Add($t.$key) }
                    }
                } catch { $lines.Add($t.uUnreadable+' '+$file.Name) }
            }
            if (!$lines.Count) { $lines.Add($t.uEmpty) }
        }
        default { throw 'invalid_request' }
    }
    if ($Request.Kind -ne 'history') {
        Write-Wtp20Json (Join-Path $Root ($id+'.json')) $record
        $lines.Add('ID '+$id)
    }
    [pscustomobject]@{Text=($lines -join [Environment]::NewLine)}
}
