# Part of v20\classic (loaded by Classic.ps1): the classic (v19) session list.

function Get-Wtp20ClassicSessions {
    # AUDIT: MIG-06 - was inline in the v19 bridge and read $script:RootFolder and $script:Manifest.UserSid;
    # the same code with both as parameters. Each folder and manifest still passes the Legacy trust check.
    param([Parameter(Mandatory = $true)][string]$Root, $UserSid)
    if (![IO.Directory]::Exists($Root)) { return }
    foreach ($dir in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction Stop)) {
            $path=Join-Path $dir.FullName 'manifest.json'
            if (!(Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            # AUDIT: RC3-26 (section 6 item 07) - a session whose manifest cannot be trusted or read is one
            # damaged row (no undo) instead of disappearing from the history. The owner of such a
            # manifest is unknown, so the row names only the folder and the reason code.
            $stage='untrusted'
            try {
                Assert-WtpLegacyTrustedItem -Path $dir.FullName
                Assert-WtpLegacyTrustedItem -Path $path
                $stage='unreadable'
                $receipt=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($null -eq $receipt -or $receipt -is [string] -or $receipt -is [array]) { throw 'manifest_not_object' }
                $stage='read'
                # AUDIT: RC2-11 - the classic code runs under Set-StrictMode -Version Latest, where reading a
                # missing property throws and the catch below would drop the whole session. Older
                # manifests lack some sections, and an entry gets RollbackStatus only when a rollback
                # reaches it, so every field is read through PSObject (no helper: the list also runs alone).
                $field={ param($Object,[string]$Name) if ($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name]) { $Object.PSObject.Properties[$Name].Value } }
                if ([string](& $field $receipt 'SessionId') -cne $dir.Name -or (& $field $receipt 'UserSid') -ne $UserSid) { continue }
                $power=& $field $receipt 'Power'
                # AUDIT: P0-03 - the undo scope comes from what the session journal holds, not from
                # the mode name. Hardening also writes Registry values, so 'Hardening' alone missed them.
                # AUDIT: RC2-11 - only entries the rollback has not closed are still undoable; a
                # fully restored session stays in the timeline but offers no undo.
                $sections=@(
                    @{Module='Registry';Items=(& $field $receipt 'Registry')},
                    @{Module='Services';Items=(& $field $receipt 'Services')},
                    @{Module='NetworkAdapterAdvanced';Items=(& $field $receipt 'NetworkAdapterAdvanced')},
                    @{Module='NetworkAdapterPower';Items=(& $field $receipt 'NetworkAdapterPower')},
                    @{Module='Defender';Items=(& $field $receipt 'DefenderExclusions')},
                    @{Module='DNS';Items=(& $field $receipt 'DnsTransactions')}
                )
                $powerItems=@(& $field $power 'Transactions' | Where-Object { $_ })
                $sections+=@{Module='Power';Items=$powerItems}
                $modules=New-Object System.Collections.Generic.List[string]
                $total=0
                $open=0
                foreach ($section in $sections) {
                    $items=@($section.Items | Where-Object { $_ })
                    $total+=$items.Count
                    $remaining=@($items | Where-Object { [string](& $field $_ 'RollbackStatus') -notin @('RolledBack','Skipped') })
                    if ($remaining.Count) {
                        $open+=$remaining.Count
                        if (!$modules.Contains($section.Module)) { [void]$modules.Add($section.Module) }
                    }
                }
                if (!$powerItems.Count -and $null -ne $power -and $null -ne $power.PSObject.Properties['ActiveBefore']) {
                    # A v19 session from before power transactions keeps one legacy undo entry.
                    # AUDIT: RC3-04 (P0-04) - the rollback now records its result on the Power section.
                    $total++
                    if ([string](& $field $power 'RollbackStatus') -notin @('RolledBack','Skipped')) {
                        $open++
                        if (!$modules.Contains('Power')) { [void]$modules.Add('Power') }
                    }
                }
                foreach ($entry in @(& $field $receipt 'AdvancedOperations' | Where-Object { $_ })) {
                    $total++
                    if ([string](& $field $entry 'RollbackStatus') -in @('RolledBack','Skipped')) { continue }
                    $open++
                    $module=[string](& $field $entry 'Module')
                    if (!$module) { $module='AdvancedOperations' }
                    if (!$modules.Contains($module)) { [void]$modules.Add($module) }
                }
                if (!$total) { continue }
                [pscustomobject]@{SessionId=$dir.Name;CreatedAt=$receipt.CreatedAt;Mode=$receipt.Mode;Modules=@($modules.ToArray())
                    Total=$total;Rollbackable=$open}
            } catch {
                Write-Verbose $_.Exception.Message
                # A manifest that was read but failed later (a strict-mode surprise) keeps the old rule:
                # its owner is known only after a full read, so it is not shown to everybody.
                if ($stage -ne 'read') {
                    [pscustomobject]@{SessionId=$dir.Name;CreatedAt=$dir.CreationTime.ToString('o');Mode='';Modules=@()
                        Total=0;Rollbackable=0;Damaged=$true;Reason=$stage}
                }
            }
        }
}
