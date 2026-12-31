# AUDIT: U15-DRIFT
function Assert-WtpRegistryPostImage($entry,[string]$path,[string]$name,[bool]$existed) {
    if ($entry.PSObject.Properties['NewValue'] -and $null -ne $entry.NewValue) {
        $live=if (Test-Path -LiteralPath $path) { Get-Item -LiteralPath $path -ErrorAction Stop }
        $present=$live -and ($live.GetValueNames() -contains $name)
        if (!$present) {
            if ($existed) { throw 'rollback_conflict' }
        } else {
            $kind=[string]$live.GetValueKind($name)
            $now=$live.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $equalOld=$existed -and $kind -eq [string]$entry.OldType -and ((@($now) | ConvertTo-Json -Compress) -ceq (@($entry.OldValue) | ConvertTo-Json -Compress))
            if (!$equalOld -and ($kind -ne [string]$entry.NewType -or ((@($now) | ConvertTo-Json -Compress) -cne (@($entry.NewValue) | ConvertTo-Json -Compress)))) { throw 'rollback_conflict' }
        }
    }
}
