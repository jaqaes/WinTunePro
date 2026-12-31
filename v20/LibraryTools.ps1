# Loaded in the Engine module (Engine.psm1).
# AUDIT: A2-13 A2-14 - the WinTunePro 19 Library in the window: recipes (a saved profile with its DNS and search
# choice) and the comparison of any two sessions. A recipe only fills the choice on the Optimize page; the
# plan, the consent and the undo stay those of the profile. Reads only, except saving a recipe file.

function Get-Wtp20RecipeFolder { Get-Wtp20StatePath 'recipes' }

function ConvertTo-Wtp20RecipeProfile([string]$Name) {
    # WinTunePro 19 profile names map to the profile ids of this window; unknown names are dropped.
    $map=@{safe='safe';balanced='balanced';maximum='maximum';gaming='gaming';workstation='workstation';lowend='low-end';laptop='laptop'
        laptopgamingsafe='laptop-gaming-safe';gaminglaptop='gaming-laptop';officelaptop='office-laptop';lowram='low-ram';batterysaver='battery-saver'
        performancefeel='snappy';snappy='snappy';performance='performance';privacy='privacy';autosafe='auto-safe';autofull='auto-full'}
    $key=($Name -replace '[^A-Za-z]','').ToLowerInvariant()
    $id=if ($map.ContainsKey($key)) { $map[$key] } else { $Name.ToLowerInvariant() }
    if ($id -in @(Get-Wtp20ProfileCatalog | ForEach-Object { [string]$_.Id }) -and $id -notin @(Get-Wtp20PreviewOnlyProfiles)) { return $id }
    return ''
}

function ConvertTo-Wtp20Recipe($Data,[string]$Source,[string]$Path) {
    $field={ param($Name,$Default) $p=$Data.PSObject.Properties[$Name]; if ($p -and $null -ne $p.Value -and [string]$p.Value) { $p.Value } else { $Default } }
    $profile=ConvertTo-Wtp20RecipeProfile ([string](& $field 'Profile' ''))
    if (!$profile) { return $null }
    $dns=[string](& $field 'DnsMode' 'Keep')
    if ($dns -notin @('Keep','Google','Cloudflare','Quad9')) { $dns='Keep' }
    $search=[string](& $field 'SearchIndexingMode' (& $field 'SearchMode' 'Keep'))
    if ($search -notin @('Keep','Manual')) { $search='Keep' }
    [pscustomobject]@{Id=([IO.Path]::GetFileNameWithoutExtension($Path)+'|'+$Source);Name=[string](& $field 'Name' ([IO.Path]::GetFileNameWithoutExtension($Path)))
        Description=[string](& $field 'Description' '');EffectLabel=[string](& $field 'EffectLabel' '');Profile=$profile;DnsMode=$dns;SearchIndexingMode=$search;Source=$Source;Path=$Path}
}

function Get-Wtp20Recipes {
    # The starter recipe, then the window's recipes, then those WinTunePro 19 saved (read only).
    param([ValidateSet('pl','en')][string]$Language='pl')
    $items=New-Object System.Collections.Generic.List[object]
    [void]$items.Add([pscustomobject]@{Id='starter|builtin';Name=(Get-Wtp20Text 'recipeStarterName' $Language);Description=(Get-Wtp20Text 'recipeStarterBody' $Language)
        EffectLabel=(Get-Wtp20Text 'recipeStarterEffect' $Language);Profile='safe';DnsMode='Keep';SearchIndexingMode='Keep';Source='builtin';Path=''})
    $legacy=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)) 'WinTunePro-State-v18\Legacy\Library\Recipes'
    foreach ($place in @(@{Folder=(Get-Wtp20RecipeFolder);Source='v20'},@{Folder=$legacy;Source='v19'})) {
        if (![IO.Directory]::Exists($place.Folder)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $place.Folder -File -Filter '*.json' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            if ($file.Length -gt 64KB) { continue }
            try { $recipe=ConvertTo-Wtp20Recipe (Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json) $place.Source $file.FullName } catch { $recipe=$null }
            if ($recipe) { [void]$items.Add($recipe) }
        }
    }
    return @($items.ToArray())
}

function Get-Wtp20RecipeView {
    param([ValidateSet('pl','en')][string]$Language='pl')
    $recipes=@(Get-Wtp20Recipes -Language $Language)
    $lines=@(,@('recipeCount',$recipes.Count))+@($recipes | ForEach-Object { @{Raw=('{0} — {1} · DNS {2} · {3}' -f $_.Name,$_.Profile,$_.DnsMode,$_.SearchIndexingMode)} })
    $view=New-Wtp20SuiteText $lines
    $view | Add-Member -NotePropertyName Recipes -NotePropertyValue $recipes
    return $view
}

function Save-Wtp20Recipe {
    # A new file in the window's recipe folder; an existing recipe is never overwritten.
    param([Parameter(Mandatory=$true)][string]$Profile,[string]$DnsMode='Keep',[string]$SearchIndexingMode='Keep',[string]$Name='')
    $id=ConvertTo-Wtp20RecipeProfile $Profile
    if (!$id) { throw 'recipe_profile_invalid' }
    if ($DnsMode -notin @('Keep','Google','Cloudflare','Quad9') -or $SearchIndexingMode -notin @('Keep','Manual')) { throw 'recipe_profile_invalid' }
    if (!$Name) { $Name=('{0} · DNS {1} · {2} · {3}' -f $id,$DnsMode,$SearchIndexingMode,(Get-Date -Format 'yyyy-MM-dd HH:mm')) }
    $path=Join-Path (Get-Wtp20RecipeFolder) ('recipe-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,6)+'.json')
    Write-Wtp20Json $path ([ordered]@{SchemaVersion='wtp20.recipe/1';Name=$Name;Description='';EffectLabel='';Profile=$id;DnsMode=$DnsMode;SearchIndexingMode=$SearchIndexingMode;CreatedAt=[DateTimeOffset]::Now.ToString('o')})
    New-Wtp20SuiteText @(@('recipeSaved',$Name),@{Raw=$path})
}

function Get-Wtp20SessionMeasurements {
    # Every saved before/after measurement (F-01), newest first.
    $folder=Get-Wtp20StatePath 'measurements'
    $rows=@(if ([IO.Directory]::Exists($folder)) {
        foreach ($file in @(Get-ChildItem -LiteralPath $folder -File -Filter '*.json' -ErrorAction SilentlyContinue)) {
            try {
                $record=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                $m=$record.Measurement
                [pscustomobject]@{SessionId=[string]$record.SessionId;MeasuredAt=[string]$m.MeasuredAt;Verdict=[string]$m.Verdict;Metrics=@($m.Metrics)}
            } catch { continue }
        }
    })
    $sorted=@($rows | Sort-Object MeasuredAt -Descending)
    $view=New-Wtp20SuiteText @(,@('sessionMeasurementCount',$sorted.Count))
    $view | Add-Member -NotePropertyName Sessions -NotePropertyValue $sorted
    return $view
}

function Compare-Wtp20SessionMeasurements {
    # The state after session A against the state after session B (medians of five readings), with the
    # threshold of F-01: 5 percentage points of CPU load, 5% of free memory.
    param([Parameter(Mandatory=$true)][string]$First,[Parameter(Mandatory=$true)][string]$Second,[double]$Threshold=5)
    if ($First -eq $Second) { throw 'different_sessions_required' }
    $left=Get-Wtp20Measurement $First
    $right=Get-Wtp20Measurement $Second
    if (!$left -or !$right) { throw 'session_measurement_missing' }
    $older,$newer=if ([string]$left.MeasuredAt -le [string]$right.MeasuredAt) { @(@{Id=$First;M=$left},@{Id=$Second;M=$right}) } else { @(@{Id=$Second;M=$right},@{Id=$First;M=$left}) }
    $lines=New-Object System.Collections.Generic.List[object]
    [void]$lines.Add(@('sessionCompareHead',$older.Id,$newer.Id))
    $found=0
    foreach ($spec in @(@{Name='CpuLoad';Key='sessionCompareCpu';Lower=$true;Points=$true},@{Name='MemoryFreeGB';Key='sessionCompareMemory';Lower=$false;Points=$false})) {
        $a=@($older.M.Metrics | Where-Object { $_.Name -eq $spec.Name }) | Select-Object -First 1
        $b=@($newer.M.Metrics | Where-Object { $_.Name -eq $spec.Name }) | Select-Object -First 1
        if (!$a -or !$b) { continue }
        $found++
        $change=if ($spec.Points) { [double]$b.After-[double]$a.After } elseif ([double]$a.After -gt 0) { 100*([double]$b.After-[double]$a.After)/[double]$a.After } else { 0 }
        $direction=if ([Math]::Abs($change) -le $Threshold) { 'sessionTrendSame' } elseif (($change -lt 0) -eq $spec.Lower) { 'sessionTrendBetter' } else { 'sessionTrendWorse' }
        [void]$lines.Add(@($spec.Key,[Math]::Round([double]$a.After,2),[Math]::Round([double]$b.After,2),[Math]::Round($change,1),@{Key=$direction}))
    }
    if (!$found) { [void]$lines.Add('sessionCompareNoMetric') }
    [void]$lines.Add('sessionCompareNote')
    New-Wtp20SuiteText $lines.ToArray()
}
