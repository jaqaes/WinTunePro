# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: language, object helpers, administrator check, change lock, state folders, JSON files, sessions, action catalog loading.
function Set-Wtp18UiLanguage {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][ValidateSet('pl','en')][string]$Language)
    $script:Wtp18UiLanguage = $Language
    return $Language
}

function Resolve-Wtp18Language {
    param([string]$Language = '')
    if ($Language -eq 'pl' -or $Language -eq 'en') { return $Language }
    return $script:Wtp18UiLanguage
}

# AUDIT: MIG-12 - engine texts live in the same catalogs as the window (pl-PL.json, en-US.json);
# no Polish literal stays in the engine code. The catalogs are read once per module scope.
$script:Wtp18TextCatalogCache = @{}
function Get-Wtp18TextCatalog {
    param([ValidateSet('pl','en')][string]$Language = 'pl',$Cache=$script:Wtp18TextCatalogCache,[string]$Root=$script:Wtp18ModuleRoot)
    if (-not $Cache.ContainsKey($Language)) {
        $name = if ($Language -eq 'pl') { 'pl-PL.json' } else { 'en-US.json' }
        $path = Join-Path $Root $name
        $Cache[$Language] = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    }
    return $Cache[$Language]
}

function Get-Wtp18CatalogText {
    param([Parameter(Mandatory=$true)][string]$Key,[ValidateSet('pl','en')][string]$Language = 'pl')
    $property = (Get-Wtp18TextCatalog $Language).PSObject.Properties[$Key]
    if (-not $property) { throw ('missing_text: ' + $Key) }
    return [string]$property.Value
}

function Get-Wtp18CatalogPairs {
    # Every catalog key under a prefix as <rest-of-key> = @{ pl = ...; en = ... }.
    param(
        [Parameter(Mandatory=$true)][string]$Prefix,
        $Polish = (Get-Wtp18TextCatalog 'pl'),
        $English = (Get-Wtp18TextCatalog 'en')
    )
    $pairs = @{}
    foreach ($property in @($Polish.PSObject.Properties)) {
        $name = [string]$property.Name
        if (-not $name.StartsWith($Prefix,[StringComparison]::Ordinal)) { continue }
        $enProperty = $English.PSObject.Properties[$name]
        if (-not $enProperty) { throw ('missing_text: ' + $name) }
        $pairs[$name.Substring($Prefix.Length)] = @{ pl = [string]$property.Value; en = [string]$enProperty.Value }
    }
    return $pairs
}

function Set-Wtp18ObjectNoteProperty {
    param(
        [Parameter(Mandatory=$true)]$InputObject,
        [Parameter(Mandatory=$true)][string]$Name,
        $Value
    )
    if ($InputObject.PSObject.Properties[$Name]) {
        $InputObject.PSObject.Properties[$Name].Value = $Value
    } else {
        Add-Member -InputObject $InputObject -MemberType NoteProperty -Name $Name -Value $Value -Force
    }
}


function Get-Wtp18ObjectNoteProperty {
    param(
        $InputObject,
        [Parameter(Mandatory=$true)][string]$Name,
        $Default = $null
    )
    if ($null -eq $InputObject) { return $Default }
    if ([string]::IsNullOrWhiteSpace($Name)) { return $Default }
    try {
        if ($InputObject -is [System.Collections.IDictionary]) {
            if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        }
    } catch {
        return $Default
    }
    try {
        $prop = $InputObject.PSObject.Properties[$Name]
        if ($prop) { return $prop.Value }
    } catch {
        return $Default
    }
    return $Default
}

function Get-Wtp18ObjectArrayProperty {
    param(
        $InputObject,
        [Parameter(Mandatory=$true)][string]$Name
    )
    $value = Get-Wtp18ObjectNoteProperty -InputObject $InputObject -Name $Name -Default @()
    if ($null -eq $value) { return @() }
    return @($value)
}

function Test-Wtp18Administrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Assert-Wtp18Administrator {
    param([string]$Operation = 'This operation')
    if (-not (Test-Wtp18Administrator)) {
        throw ($Operation + ' requires an elevated PowerShell session. Run as Administrator and retry.')
    }
}

function Enter-Wtp18ExclusiveMutation {
    param([string]$Operation = 'mutation')

    $mutex = $null
    try {
        $mutex = [System.Threading.Mutex]::new($false, 'Global\WinTunePro.V18.Mutation')
        $acquired = $false
        try {
            $acquired = $mutex.WaitOne(0, $false)
        } catch [System.Threading.AbandonedMutexException] {
            # The prior process died while holding the mutex. Ownership transfers
            # to this process; the persisted journal remains the recovery source.
            $acquired = $true
        }
        if (-not $acquired) {
            $mutex.Dispose()
            throw ('WinTunePro v18 refused to start ' + $Operation + ' because another Apply/Rollback operation is already running.')
        }
        return $mutex
    } catch {
        if ($null -ne $mutex) {
            try { $mutex.Dispose() } catch { $null = $_ }
        }
        throw
    }
}

function Exit-Wtp18ExclusiveMutation {
    param($Mutex)
    if ($null -eq $Mutex) { return }
    try { $Mutex.ReleaseMutex() } catch { $null = $_ }
    try { $Mutex.Dispose() } catch { $null = $_ }
}


function New-Wtp18Directory {
    param([Parameter(Mandatory=$true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'New-Wtp18Directory: empty path' }

    $originalPath = $Path
    try {
        $normalized = [Environment]::ExpandEnvironmentVariables($Path)
        if (-not [System.IO.Path]::IsPathRooted($normalized)) {
            $normalized = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $normalized))
        } else {
            $normalized = [System.IO.Path]::GetFullPath($normalized)
        }

        if ([System.IO.File]::Exists($normalized) -and -not [System.IO.Directory]::Exists($normalized)) {
            throw ('target path exists as a file, not directory: ' + $normalized)
        }

        if (-not [System.IO.Directory]::Exists($normalized)) {
            [void][System.IO.Directory]::CreateDirectory($normalized)
        }

        # Some Windows builds / protected folders can lag PowerShell provider readback.
        # Validate through .NET first, then Test-Path only as secondary confirmation.
        if (-not [System.IO.Directory]::Exists($normalized)) {
            Start-Sleep -Milliseconds 100
        }

        if (-not [System.IO.Directory]::Exists($normalized)) {
            throw ('directory was not created: ' + $normalized)
        }

        return ([System.IO.DirectoryInfo]::new($normalized)).FullName
    } catch {
        throw ('New-Wtp18Directory failed for "' + $originalPath + '": ' + $_.Exception.Message)
    }
}


function Get-Wtp18ProjectRoot {
    param([string]$ProjectRoot = '')
    if (-not [string]::IsNullOrWhiteSpace($ProjectRoot)) {
        return (Get-Item -LiteralPath $ProjectRoot -ErrorAction Stop).FullName
    }
    return $script:Wtp18ModuleRoot
}

function Get-Wtp18DataRoot {
    param([string]$ProjectRoot = '')
    return (Join-Path (Get-Wtp18ProjectRoot -ProjectRoot $ProjectRoot) 'data\v18')
}


function Get-Wtp18ServiceStartModeSafe {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        $FallbackObject = $null
    )
    try {
        if ($FallbackObject -and $FallbackObject.PSObject.Properties['StartType']) {
            return [string]$FallbackObject.StartType
        }
    } catch { $null = $_ }
    try {
        $escaped = $Name -replace "'", "''"
        $cim = Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_Service -Filter ("Name='" + $escaped + "'") -ErrorAction Stop
        if ($cim -and $cim.StartMode) { return [string]$cim.StartMode }
    } catch {
        # AUDIT: Z-04 - no Get-WmiObject fallback: it has no time limit, and when CIM fails WMI is the
        # same broken service underneath.
        $null = $_
    }
    return $null
}

function Get-Wtp18RunsRoot {
    param([string]$ProjectRoot = '')

    # Production recovery state is product-scoped, not extraction-path-scoped.
    # A portable ZIP may be moved or renamed after Apply; rollback must still
    # discover the same sessions. Test isolation remains available through the
    # process-scoped override, but only for non-elevated runs.
    if (Test-Wtp18Administrator) {
        $base = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
        if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:ProgramData }
        if ([string]::IsNullOrWhiteSpace($base)) { throw 'CommonApplicationData/ProgramData is unavailable.' }
    } else {
        $override = [Environment]::GetEnvironmentVariable('WTP18_RUNS_ROOT', 'Process')
        if (-not [string]::IsNullOrWhiteSpace($override)) {
            $expandedOverride = [Environment]::ExpandEnvironmentVariables($override)
            return [System.IO.Path]::GetFullPath($expandedOverride)
        }
        $base = $env:LOCALAPPDATA
        if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:TEMP }
        if ([string]::IsNullOrWhiteSpace($base)) { $base = [System.IO.Path]::GetTempPath() }
    }

    return [System.IO.Path]::Combine($base, 'WinTunePro', 'runs', 'v18')
}

function Protect-Wtp18StateDirectory {
    param([Parameter(Mandatory=$true)][string]$Path)

    if (-not (Test-Wtp18Administrator)) {
        return (New-Wtp18Directory -Path $Path)
    }

    $commonData = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    if ([string]::IsNullOrWhiteSpace($commonData)) { $commonData = $env:ProgramData }
    if ([string]::IsNullOrWhiteSpace($commonData)) { throw 'CommonApplicationData/ProgramData is unavailable.' }

    $basePath = [System.IO.Path]::GetFullPath($commonData).TrimEnd('\')
    $targetPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    $prefix = $basePath + '\'
    if (-not $targetPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw ('state directory must be below CommonApplicationData: ' + $targetPath)
    }

    $systemSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')
    $adminsSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
    $usersSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
    # Any write-capable ACE outside SYSTEM or Builtin Administrators is
    # untrusted. Checking only broad groups misses an explicit ACE granted to
    # one ordinary local/domain user.
    # Use only atomic write/delete/ACL-management bits here. Composite values
    # such as Modify and FullControl also contain read bits; including either
    # would misclassify a read-only ReadAndExecute ACE as write-capable.
    $writeMask = (
        [System.Security.AccessControl.FileSystemRights]::WriteData -bor
        [System.Security.AccessControl.FileSystemRights]::AppendData -bor
        [System.Security.AccessControl.FileSystemRights]::WriteExtendedAttributes -bor
        [System.Security.AccessControl.FileSystemRights]::WriteAttributes -bor
        [System.Security.AccessControl.FileSystemRights]::Delete -bor
        [System.Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
        [System.Security.AccessControl.FileSystemRights]::ChangePermissions -bor
        [System.Security.AccessControl.FileSystemRights]::TakeOwnership
    )

    # Regression guard for the exact failure caught on Windows 11/PowerShell 7:
    # the ACL created below intentionally grants Builtin Users read-only access.
    $readOnlyRights = [System.Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize'
    if (($readOnlyRights -band $writeMask) -ne 0) {
        throw 'internal ACL rights mask classifies read-only access as write-capable'
    }
    if (([System.Security.AccessControl.FileSystemRights]::Write -band $writeMask) -eq 0) {
        throw 'internal ACL rights mask does not contain write-capable rights'
    }

    function Test-Wtp18DirectoryAclTrusted {
        param([Parameter(Mandatory=$true)][string]$DirectoryPath)

        $acl = Get-Acl -LiteralPath $DirectoryPath -ErrorAction Stop
        $ownerSid = $acl.GetOwner([System.Security.Principal.SecurityIdentifier])
        if ($ownerSid.Value -notin @($systemSid.Value, $adminsSid.Value)) { return $false }

        foreach ($rule in @($acl.Access)) {
            if ($rule.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) { continue }
            try {
                $ruleSid = $rule.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier])
            } catch {
                return $false
            }
            if (($rule.FileSystemRights -band $writeMask) -ne 0 -and
                $ruleSid.Value -notin @($systemSid.Value, $adminsSid.Value)) {
                return $false
            }
        }
        return $true
    }

    function Set-Wtp18DirectoryAclTrusted {
        param([Parameter(Mandatory=$true)][string]$DirectoryPath)

        $acl = Get-Acl -LiteralPath $DirectoryPath -ErrorAction Stop
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($existingRule in @($acl.Access)) {
            [void]$acl.RemoveAccessRuleAll($existingRule)
        }
        $acl.SetOwner($adminsSid)

        $inheritance = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        $propagation = [System.Security.AccessControl.PropagationFlags]::None
        $allow = [System.Security.AccessControl.AccessControlType]::Allow

        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new(
            $systemSid, [System.Security.AccessControl.FileSystemRights]::FullControl,
            $inheritance, $propagation, $allow
        ))
        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new(
            $adminsSid, [System.Security.AccessControl.FileSystemRights]::FullControl,
            $inheritance, $propagation, $allow
        ))
        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new(
            $usersSid, [System.Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize',
            $inheritance, $propagation, $allow
        ))
        Set-Acl -LiteralPath $DirectoryPath -AclObject $acl -ErrorAction Stop
    }

    try {
        $relative = $targetPath.Substring($prefix.Length)
        $parts = @($relative -split '[\\/]+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $cursor = $basePath

        foreach ($part in $parts) {
            $next = Join-Path $cursor $part
            if (Test-Path -LiteralPath $next) {
                if (-not (Test-Path -LiteralPath $next -PathType Container)) {
                    throw ('state path component is not a directory: ' + $next)
                }
                $info = [System.IO.DirectoryInfo]::new($next)
                if (($info.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    throw ('state path contains a reparse point: ' + $next)
                }
                if (-not (Test-Wtp18DirectoryAclTrusted -DirectoryPath $next)) {
                    throw ('existing state directory is not trusted; remove or quarantine it before retrying: ' + $next)
                }
            } else {
                New-Item -Path $next -ItemType Directory -ErrorAction Stop | Out-Null
                $info = [System.IO.DirectoryInfo]::new($next)
                if (($info.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    throw ('new state path unexpectedly became a reparse point: ' + $next)
                }
                Set-Wtp18DirectoryAclTrusted -DirectoryPath $next
                if (-not (Test-Wtp18DirectoryAclTrusted -DirectoryPath $next)) {
                    throw ('new state directory ACL verification failed: ' + $next)
                }
            }
            $cursor = $next
        }
        return $targetPath
    } catch {
        throw ('Could not initialize trusted WinTunePro state directory "' + $targetPath + '": ' + $_.Exception.Message)
    }
}

function Read-Wtp18Json {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [switch]$AllowBackup
    )

    # Transactional callers are strict by default. Silently accepting a stale
    # .bak while Apply is still running can discard the newest journal entry and
    # allow later mutations to continue without a complete rollback record.
    $candidates = if ($AllowBackup) { @($Path, ($Path + '.bak')) } else { @($Path) }
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in $candidates) {
        if (-not (Test-Path -LiteralPath $candidate)) {
            [void]$errors.Add('not found: ' + $candidate)
            continue
        }
        try {
            $raw = Get-Content -LiteralPath $candidate -Raw -Encoding UTF8 -ErrorAction Stop
            if ([string]::IsNullOrWhiteSpace($raw)) { throw 'JSON file is empty' }
            return ($raw | ConvertFrom-Json -ErrorAction Stop)
        } catch {
            [void]$errors.Add($candidate + ': ' + $_.Exception.Message)
        }
    }

    $backupHint = if (-not $AllowBackup -and (Test-Path -LiteralPath ($Path + '.bak'))) {
        ' A stable backup exists at "' + $Path + '.bak"; inspect it and promote it explicitly before continuing.'
    } else { '' }
    throw ('Failed to read JSON "' + $Path + '": ' + ($errors -join ' | ') + $backupHint)
}

function Write-Wtp18Json {
    param([Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)]$InputObject, [int]$Depth = 20)

    $parent = Split-Path -Parent $Path
    if ($parent) { New-Wtp18Directory -Path $parent | Out-Null }
    $tmp = $null
    $stableBackup = $Path + '.bak'
    try {
        $json = $InputObject | ConvertTo-Json -Depth $Depth
        $leaf = Split-Path -Leaf $Path
        $tmp = Join-Path $parent ('.' + $leaf + '.' + [System.Guid]::NewGuid().ToString('N') + '.tmp')
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        # Flush to the disk before the replace: after a power loss the journal must not be older
        # than the change it describes.
        $bytes = $utf8NoBom.GetBytes($json + [Environment]::NewLine)
        $stream = [System.IO.File]::Open($tmp, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }

        # Read the temporary file back before replacing the authoritative copy.
        $tmpRaw = Get-Content -LiteralPath $tmp -Raw -Encoding UTF8 -ErrorAction Stop
        $null = $tmpRaw | ConvertFrom-Json -ErrorAction Stop

        if ([System.IO.File]::Exists($Path)) {
            try {
                [System.IO.File]::Replace($tmp, $Path, $stableBackup, $true)
            } catch {
                Copy-Item -LiteralPath $Path -Destination $stableBackup -Force -ErrorAction Stop
                Move-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
            }
        } else {
            [System.IO.File]::Move($tmp, $Path)
        }

        # Prove the primary is readable before reporting success.
        $primaryRaw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
        $null = $primaryRaw | ConvertFrom-Json -ErrorAction Stop
        return $Path
    } catch {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) {
            try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
        }
        throw ('Failed to write JSON "' + $Path + '": ' + $_.Exception.Message)
    }
}

function New-Wtp18Session {
    param([string]$ProjectRoot = '', [string]$Name = 'preview')

    $runsRoot = Protect-Wtp18StateDirectory -Path (Get-Wtp18RunsRoot -ProjectRoot $ProjectRoot)

    $safeName = if ([string]::IsNullOrWhiteSpace($Name)) { 'preview' } else { ($Name -replace '[^a-zA-Z0-9_.-]', '-') }
    $path = Join-Path $runsRoot ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $safeName + '-' + [System.Guid]::NewGuid().ToString('N').Substring(0,8))
    $path = Protect-Wtp18StateDirectory -Path $path

    return [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        SessionId=(Split-Path -Leaf $path)
        Path=$path
        CreatedAt=(Get-Date).ToString('o')
    }
}

function Import-Wtp18Actions {
    param([string]$ProjectRoot = '')
    $dir = Join-Path (Get-Wtp18DataRoot -ProjectRoot $ProjectRoot) 'actions'
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction Stop | Sort-Object Name)) {
        $json = Read-Wtp18Json -Path $file.FullName
        $items = if ($json.PSObject.Properties['actions']) { @($json.actions) } else { @($json) }
        foreach ($item in $items) {
            if ($null -eq $item) { continue }
            try { $item | Add-Member -NotePropertyName SourceFile -NotePropertyValue $file.Name -Force } catch { $null = $_ }
            [void]$list.Add($item)
        }
    }
    $actions = @($list.ToArray())
    $duplicates = @($actions | Group-Object { ([string]$_.id).ToLowerInvariant() } | Where-Object { $_.Count -gt 1 })
    if ($duplicates.Count -gt 0) {
        throw ('duplicate action id(s): ' + (($duplicates | ForEach-Object { $_.Name }) -join ', '))
    }
    foreach ($action in $actions) {
        $validation = Test-Wtp18Action -Action $action
        if (-not [bool]$validation.Valid) {
            throw ('invalid action definition "' + [string]$validation.ActionId + '" from "' + [string]$action.SourceFile + '": ' + (@($validation.Errors) -join '; '))
        }
    }
    return $actions
}
