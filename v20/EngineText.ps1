# Loaded in the Engine module (Engine.psm1), before the files that build result texts.
# AUDIT: MIG-12 - the engine takes its user texts from the window catalogs pl-PL.json and en-US.json, the
# same files the window reads, so a text is written once per language and no Polish text sits in code.

$script:Wtp20TextCatalogs=@{}

function Get-Wtp20TextCatalog {
    param([ValidateSet('pl','en')][string]$Language='pl')
    if (!$script:Wtp20TextCatalogs.ContainsKey($Language)) {
        $name=if ($Language -eq 'pl') { 'pl-PL.json' } else { 'en-US.json' }
        $script:Wtp20TextCatalogs[$Language]=Get-Content -LiteralPath (Join-Path $PSScriptRoot $name) -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    return $script:Wtp20TextCatalogs[$Language]
}

function Get-Wtp20Text {
    # One catalog text; format arguments may themselves be catalog keys (@{Key='name'}) or plain values.
    param([Parameter(Mandatory=$true)][string]$Key,[ValidateSet('pl','en')][string]$Language='pl',[object[]]$Values=@())
    $property=(Get-Wtp20TextCatalog $Language).PSObject.Properties[$Key]
    if (!$property) { throw ('missing_text: '+$Key) }
    $text=[string]$property.Value
    if (@($Values).Count) {
        $resolved=@(foreach ($value in @($Values)) {
            if ($value -is [Collections.IDictionary] -and $value.Contains('Key')) { Get-Wtp20Text -Key ([string]$value.Key) -Language $Language }
            else { $value }
        })
        $text=$text -f $resolved
    }
    return $text
}

function New-Wtp20SuiteText {
    # A result in both languages from catalog lines: 'key', @('key', values...) or @{Raw='data'} for names
    # and paths that are the same in every language.
    param([object[]]$Lines)
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    foreach ($line in @($Lines)) {
        if ($null -eq $line) { continue }
        if ($line -is [string]) {
            [void]$pl.Add((Get-Wtp20Text -Key $line -Language pl))
            [void]$en.Add((Get-Wtp20Text -Key $line -Language en))
        } elseif ($line -is [Collections.IDictionary] -and $line.Contains('Raw')) {
            [void]$pl.Add([string]$line.Raw)
            [void]$en.Add([string]$line.Raw)
        } else {
            $parts=@($line)
            $values=@($parts | Select-Object -Skip 1)
            [void]$pl.Add((Get-Wtp20Text -Key ([string]$parts[0]) -Language pl -Values $values))
            [void]$en.Add((Get-Wtp20Text -Key ([string]$parts[0]) -Language en -Values $values))
        }
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}
