# AUDIT: U16-TX - one shape for intent, observation and verification, preserving legacy fields.
function Set-WtpEvidence($Record,$Before,$Expected,$Actual,[string]$Result,[string]$Failure='') {
    $event=[pscustomobject][ordered]@{
        Before=$Before;Expected=$Expected;Actual=$Actual;Verification=$Result
        Error=$Failure;Utc=[datetime]::UtcNow.ToString('o')
    }
    $Record | Add-Member -NotePropertyName Evidence -NotePropertyValue $event -Force
}
