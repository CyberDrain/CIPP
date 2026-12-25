function Invoke-CIPPBaselineDefenderIndicatorTemplate {
    <#
    .SYNOPSIS
        DefenderIndicatorTemplate executor: imports the missing values, then removes this template's retired entries
    .DESCRIPTION
        Writes from the cached read only. A retired entry whose value moved to another action is removed only once
        Defender has accepted the new entry, so a change of action never leaves a gap. Conflicting entries are never
        touched. Throws when nothing could be changed and something is still open.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    if ($null -eq $Current) { throw 'Nothing was written: CIPP does not have a complete read of the Defender indicators of this tenant yet.' }
    $Template = $Current.templateBody
    $Name = "$($Template.templateName)"
    $Values = [string[]]@($Current.missing)
    $Retired = @($Current.retiredEntries)
    $Conflicts = [string[]]@($Current.conflicts)
    if ($Values.Count -eq 0 -and $Retired.Count -eq 0 -and $Conflicts.Count -eq 0) { return [PSCustomObject]@{ Changed = $false } }

    $Indicator = @{
        indicatorType = "$($Template.indicatorType)"
        action        = "$($Template.action)"
        title         = "$($Template.title)"
        description   = if ($Template.description) { "$($Current.templateMark): $($Template.description)" } else { "$($Current.templateMark)" }
    }
    if ($Template.severity) { $Indicator.severity = "$($Template.severity)" }
    if ($Indicator.action -ceq 'Audit') { $Indicator.generateAlert = $true }

    $Accepted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $Refused = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Values.Count; $i += 500) {
        $Batch = $Values[$i..([Math]::Min($i + 499, $Values.Count - 1))]
        try {
            foreach ($Reply in (Import-CIPPDefenderIndicator -TenantFilter $TenantFilter -Values $Batch -Template $Indicator)) {
                if ($Reply.State -eq 'Accepted') { [void]$Accepted.Add($Reply.Value) }
                else { $Refused.Add([pscustomobject]@{ value = $Reply.Value; reason = $Reply.Reason ?? 'Defender did not confirm it' }) }
            }
        } catch {
            $Reason = (Get-CippException -Exception $_).NormalizedError
            foreach ($Value in $Batch) { $Refused.Add([pscustomobject]@{ value = $Value; reason = $Reason }) }
        }
    }

    $Ids = [System.Collections.Generic.List[string]]::new()
    foreach ($Entry in $Retired) {
        if (-not $Entry.awaitsNewEntry -or $Accepted.Contains($Entry.value)) { $Ids.Add($Entry.id) }
    }
    $Removed = 0
    $RemoveFailure = $null
    for ($i = 0; $i -lt $Ids.Count; $i += 500) {
        $Batch = $Ids.GetRange($i, [Math]::Min(500, $Ids.Count - $i))
        try {
            $Body = ConvertTo-Json -InputObject @{ IndicatorIds = $Batch.ToArray() } -Compress
            $null = New-GraphPOSTRequest -uri 'https://api.securitycenter.microsoft.com/api/indicators/BatchDelete' -tenantid $TenantFilter -body $Body -scope 'https://api.securitycenter.microsoft.com/.default' -AsApp $true
            $Removed += $Batch.Count
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $RemoveFailure = "CIPP could not remove retired indicators: $($ErrorMessage.NormalizedError)"
            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Defender indicator template '$($Name)': $RemoveFailure (ids $($Batch -join ', '))" -Sev 'Error' -LogData $ErrorMessage
        }
    }

    if ($Refused.Count -gt 0) {
        $First = foreach ($Item in $Refused[0..([Math]::Min(9, $Refused.Count - 1))]) { "$($Item.value) ($($Item.reason))" }
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Defender indicator template '$($Name)': $($Refused.Count) values were not added: $($First -join '; ')" -Sev 'Warning' -LogData @{ Refused = $Refused.ToArray() }
    }
    if ($Accepted.Count -gt 0 -or $Removed -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Defender indicator template '$($Name)': added $($Accepted.Count) $($Indicator.action) $($Indicator.indicatorType) indicators and removed $Removed retired ones." -Sev 'Info'
        return
    }

    $Open = [System.Collections.Generic.List[string]]::new()
    foreach ($Item in $Conflicts) { $Open.Add("$Item is already there") }
    foreach ($Item in $Refused) { $Open.Add("$($Item.value) was not added: $($Item.reason)") }
    if ($RemoveFailure) { $Open.Add($RemoveFailure) }
    if ($Open.Count -eq 0) { return [PSCustomObject]@{ Changed = $false } }
    $More = if ($Open.Count -gt 10) { " (and $($Open.Count - 10) more)" }
    $Kept = if ($Conflicts.Count -gt 0) { ' CIPP never changes an entry it did not create.' }
    throw "Nothing was changed for Defender indicator template '$($Name)': $($Open.GetRange(0, [Math]::Min(10, $Open.Count)) -join '; ')$More.$Kept"
}
