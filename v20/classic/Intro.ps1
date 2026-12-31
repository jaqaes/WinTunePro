# Part of v20\classic: the version line and intro of the classic console output.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\core.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Get-Wtp19IntroVersion {
    param([string]$Path,[string]$FallbackVersion='')
    try {
        $data=Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if([string]::IsNullOrWhiteSpace([string]$data.Version) -or [string]::IsNullOrWhiteSpace([string]$data.Channel)){throw 'Incomplete version metadata.'}
        $raw=([string]$data.Channel).ToLowerInvariant()
        $channel=if($raw -in @('release','stable','ga')){''}else{[string]$data.Channel}
        return [pscustomobject]@{Version=[string]$data.Version;Channel=$channel}
    } catch { return [pscustomobject]@{Version=$FallbackVersion;Channel=''} }
}

function Show-Wtp19Intro {
    # A decorative welcome animation, followed by an explicit Enter gate.
    param([string]$Version='', [string]$Channel='', [ValidateSet('pl','en')][string]$Language='en', [switch]$SkipAnimation, [switch]$ArtOnly, [switch]$ConfirmationOnly)
    $interactive=$false
    if(-not $ConfirmationOnly) {
    try {$interactive=(-not [Console]::IsOutputRedirected) -and (-not [Console]::IsInputRedirected) -and (-not $script:WtpNonInteractive)}catch{}
    $welcome=@(
        ' _       __________    __________  __  _________',
        '| |     / / ____/ /   / ____/ __ \/  |/  / ____/',
        '| | /| / / __/ / /   / /   / / / / /|_/ / __/   ',
        '| |/ |/ / /___/ /___/ /___/ /_/ / /  / / /___   ',
        '|__/|__/_____/_____/\____/\____/_/  /_/_____/   '
    )
    $name = @(
        ' _       ___     ______                 ____           ',
        '| |     / (_)___/_  __/_  ______  ___  / __ \_________ ',
        '| | /| / / / __ \/ / / / / / __ \/ _ \/ /_/ / ___/ __ \',
        '| |/ |/ / / / / / / / /_/ / / / /  __/ ____/ /  / /_/ /',
        '|__/|__/_/_/ /_/_/  \__,_/_/ /_/\___/_/   /_/   \____/ '
    )
    $palette=@('Red','Yellow','Green','Cyan','Blue','Magenta')
    $lines=@($welcome)+@('')+@($name)
    $compact=$false
    if($interactive) {
        try {
            $size=$Host.UI.RawUI.WindowSize
            $maxWidth=($lines | Measure-Object -Property Length -Maximum).Maximum
            if($size.Width -le $maxWidth -or $size.Height -lt ($lines.Count+11)) {
                # A small window gets complete words rather than clipped artwork.
                $lines=@('WELCOME','WinTunePro')
                $compact=$true
            }
            Clear-Host
        } catch { $lines=@('WELCOME','WinTunePro'); $compact=$true }
    }
    $skip=[bool]$SkipAnimation
    function Wait-WtpIntroTicks {
        param([int]$Ticks)
        if(-not $interactive -or $skip){return $skip}
        for($tick=0;$tick -lt $Ticks;$tick++) {
            try { if([Console]::KeyAvailable){$null=[Console]::ReadKey($true);return $true} } catch { return $true }
            Start-Sleep -Milliseconds 25
        }
        return $false
    }
    $greeting=if($Language -eq 'pl'){'WITAJ W WinTunePro'}else{'WELCOME TO WinTunePro'}
    Write-Host $greeting -ForegroundColor Cyan
    if($interactive){Write-Host $(if($Language -eq 'pl'){'Dowolny klawisz: pomiń animację.'}else{'Any key: skip animation.'}) -ForegroundColor DarkGray}
    for($row=0;$row -lt $lines.Count;$row++) {
        for($column=0;$column -lt $lines[$row].Length;$column+=6) {
            Write-Host $lines[$row].Substring($column,[Math]::Min(6,$lines[$row].Length-$column)) -NoNewline -ForegroundColor $palette[($row+[int]($column/6)) % $palette.Count]
        }
        Write-Host ''
        $skip=Wait-WtpIntroTicks -Ticks 3
    }

    # This bar animates the welcome screen only. It is not a progress percentage.
    Write-Host $(if($Language -eq 'pl'){'Animacja powitalna'}else{'Welcome animation'}) -ForegroundColor DarkGray
    $barWidth=53
    if($interactive -and (Get-Variable -Name size -ErrorAction SilentlyContinue)) {
        try {
            $limit=[int]$size.Width - 2
            if($limit -lt 16){$barWidth=16}
            elseif($limit -lt $barWidth){$barWidth=$limit}
        } catch {}
    }
    $frames=8
    for($frame=0;$frame -le $frames;$frame++) {
        $fill=if($skip -or -not $interactive -or $frame -eq $frames){$barWidth}else{[int][Math]::Floor($barWidth * $frame / $frames)}
        $bar='['+('#' * $fill)+('-' * ($barWidth-$fill))+']'
        Write-Host ("`r"+$bar) -NoNewline -ForegroundColor $(if($fill -eq $barWidth){'Green'}else{'Cyan'})
        if($fill -eq $barWidth){break}
        $skip=Wait-WtpIntroTicks -Ticks 1
    }
    Write-Host ''
    $script:WtpIntroCompact=[bool]$compact
    if($ArtOnly){ return }
    }
    if($ConfirmationOnly) {
        $interactive=$false
        try {$interactive=(-not [Console]::IsOutputRedirected) -and (-not [Console]::IsInputRedirected) -and (-not $script:WtpNonInteractive)}catch{}
        $savedCompact=Get-Variable -Name WtpIntroCompact -Scope Script -ErrorAction SilentlyContinue
        $compact=[bool]($savedCompact -and $savedCompact.Value)
    }

    $admin=if($Language -eq 'pl'){'nieustalony'}else{'unknown'}
    try {
        $principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        $elevated=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $admin=if($elevated){if($Language -eq 'pl'){'tak'}else{'yes'}}else{if($Language -eq 'pl'){'nie'}else{'no'}}
    }catch{}
    $versionLine='WinTunePro '+$Version
    if(-not [string]::IsNullOrWhiteSpace($Channel)){$versionLine=$versionLine+' '+$Channel}
    Write-Host $versionLine -ForegroundColor Cyan
    Write-Host ($(if($Language -eq 'pl'){'Język: PL | Administrator: '}else{'Language: EN | Administrator: '})+$admin) -ForegroundColor Gray
    Write-Host $(if($Language -eq 'pl'){'Gotowe.'}else{'Ready.'}) -ForegroundColor Green
    if($interactive) {
        Write-Host '[ ENTER ] START' -ForegroundColor Green
        if(-not $compact){Write-Host $(if($Language -eq 'pl'){'Naciśnij Enter, aby przejść do programu.'}else{'Press Enter to open the application.'}) -ForegroundColor Gray}
        # Keys used to skip the animation are consumed above. Only a fresh
        # Enter on the complete start screen authorizes leaving this screen.
        do {
            try { $key=[Console]::ReadKey($true) }
            catch { throw $(if($Language -eq 'pl'){'Nie można odczytać Enter. Uruchom program w interaktywnej konsoli.'}else{'Cannot read Enter. Run the application in an interactive console.'}) }
        } while($key.Key -ne [ConsoleKey]::Enter)
    }
}
