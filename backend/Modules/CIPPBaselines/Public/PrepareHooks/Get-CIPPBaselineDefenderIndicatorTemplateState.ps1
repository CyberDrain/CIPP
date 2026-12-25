function Get-CIPPBaselineDefenderIndicatorTemplateState {
    <#
    .SYNOPSIS
        Prepare hook for DefenderIndicatorTemplate: what is missing, what conflicts and what this template must take back
    .DESCRIPTION
        Reads only the cached indicators. An indicator is this template's when its description starts with the
        template's mark for the action the entry has now, and it is not limited to device groups; an entry somebody
        edited in Defender is theirs. A value is present when any entry has the template's action for all devices
        and has not expired.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Reference = "$($Item.Variables.defenderIndicatorTemplate.value ?? $Item.Variables.defenderIndicatorTemplate)"
    if ([string]::IsNullOrWhiteSpace($Reference)) { return @{ Current = $null; ConfigError = $true } }

    $Table = Get-CippTable -tablename 'templates'
    $SafeReference = ConvertTo-CIPPODataFilterValue -Value $Reference
    $Entity = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderIndicatorTemplate' and RowKey eq '$SafeReference'"
    $Template = if ($Entity.JSON) { [CIPP.CippJson]::ConvertFromJson($Entity.JSON, $null) }
    if (-not $Template.indicatorType -or -not $Template.action) {
        return @{ Current = $null; ConfigError = $true; NoDataReason = 'the selected Defender indicator template no longer exists. Pick the template again in the baseline.' }
    }
    if ($null -eq $Template.values) {
        return @{ Current = $null; ConfigError = $true; NoDataReason = 'the Defender indicator template is missing its list of values. Repair the template or save an empty list to withdraw its indicators.' }
    }

    $Fields = [string[]]@('id', 'indicatorValue', 'indicatorType', 'action', 'description', 'expirationTime', 'rbacGroupNames', 'rbacGroupIds')
    $Count = $null
    $Cached = [System.Collections.Generic.List[object]]::new()
    foreach ($Row in (Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderIndicators')) {
        if ($Row.RowKey -eq 'DefenderIndicators-Count') {
            if ($null -ne $Row.DataCount) { $Count = [int]$Row.DataCount }
            continue
        }
        $Cached.Add([CIPP.CippJson]::ConvertFromJson($Row.Data, $Fields))
    }
    if ($null -eq $Count -or $Count -ne $Cached.Count) {
        if ($null -ne $Count -or $Cached.Count -gt 0) {
            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "The cached Defender indicators are incomplete ($($Cached.Count) of $Count), so nothing was compared. Sync the Defender Indicators data." -Sev 'Warning'
        }
        return @{ Current = $null }
    }

    $Type = "$($Template.indicatorType)"
    $Action = "$($Template.action)"
    # Repository imports can skip the template editor's normalisation.
    $Wanted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($Value in $Template.values) { [void]$Wanted.Add("$Value".Trim().ToLowerInvariant()) }
    $TemplateMark = "CIPP template $($Reference.Substring(0, 8)) "

    $Present = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $Blocked = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $Conflicts = [System.Collections.Generic.List[string]]::new()
    $Retired = [System.Collections.Generic.List[object]]::new()
    foreach ($Entry in $Cached) {
        if ($Entry.indicatorType -cne $Type -or ($Entry.expirationTime -and ($Entry.expirationTime -as [datetimeoffset]) -le [datetimeoffset]::UtcNow)) { continue }
        $Value = "$($Entry.indicatorValue)".Trim().ToLowerInvariant()
        $Listed = $Wanted.Contains($Value)
        $Description = "$($Entry.description)"
        if (-not $Listed -and -not $Description.StartsWith($TemplateMark, [System.StringComparison]::Ordinal)) { continue }
        $Grouped = @($Entry.rbacGroupIds).Where({ $null -ne $_ }, 'First').Count -gt 0 -or @($Entry.rbacGroupNames).Where({ $_ }, 'First').Count -gt 0
        $Mark = "$TemplateMark$($Entry.action)"
        $Ours = -not $Grouped -and $Description.StartsWith($Mark, [System.StringComparison]::Ordinal) -and ($Description.Length -eq $Mark.Length -or -not [char]::IsLetter($Description[$Mark.Length]))

        if ($Ours -and (-not $Listed -or $Entry.action -cne $Action)) {
            $Retired.Add([pscustomobject]@{ id = "$($Entry.id)"; value = $Value; action = "$($Entry.action)" })
        }
        if (-not $Listed) { continue }
        if ($Entry.action -ceq $Action -and -not $Grouped) {
            [void]$Present.Add($Value)
        } elseif (-not $Ours) {
            [void]$Blocked.Add($Value)
            $Origin = if ($Description -cmatch '\ACIPP template ([0-9a-f]{8}) ' -and $Matches[1] -cne $Reference.Substring(0, 8)) { ', from another CIPP template' }
            $Scope = if ($Grouped) { ', for specific device groups' }
            $Conflicts.Add("$Value ($($Entry.action)$Scope$Origin)")
        }
    }

    $Missing = [System.Collections.Generic.List[string]]::new()
    foreach ($Value in $Wanted) {
        if (-not $Present.Contains($Value) -and -not $Blocked.Contains($Value)) { $Missing.Add($Value) }
    }
    foreach ($Entry in $Retired) {
        $Entry.PSObject.Properties.Add([psnoteproperty]::new('awaitsNewEntry', ($Wanted.Contains($Entry.value) -and -not $Present.Contains($Entry.value))))
    }
    $RetiredRows = [string[]]@(foreach ($Entry in $Retired) { "$($Entry.value) ($($Entry.action))" })
    $Missing.Sort([System.StringComparer]::Ordinal)
    $Conflicts.Sort([System.StringComparer]::Ordinal)
    [Array]::Sort($RetiredRows, [System.StringComparer]::Ordinal)

    $Current = [PSCustomObject]@{
        missing   = $Missing.ToArray()
        conflicts = $Conflicts.ToArray()
        retired   = $RetiredRows
    }
    # Carried for the executor, not graded.
    $Current.PSObject.Properties.Add([psnoteproperty]::new('templateBody', $Template))
    $Current.PSObject.Properties.Add([psnoteproperty]::new('templateMark', "$TemplateMark$Action"))
    $Current.PSObject.Properties.Add([psnoteproperty]::new('retiredEntries', $Retired.ToArray()))

    @{
        Expected = [PSCustomObject]@{ missing = @(); conflicts = @(); retired = @() }
        Current  = $Current
    }
}
