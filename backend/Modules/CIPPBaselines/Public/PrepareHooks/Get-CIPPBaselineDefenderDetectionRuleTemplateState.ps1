function Get-CIPPBaselineDefenderDetectionRuleTemplateState {
    <#
    .SYNOPSIS
        Prepare hook for DefenderDetectionRuleTemplate: compares this template's rule with the cached custom detections
    .DESCRIPTION
        Reads only the template table and the cached custom detections. The rule of a template has the id
        cipp-<template id>; no other rule is ever changed. Another rule with the same name or alert title is a
        conflict. A rule missing from Microsoft's list right after CIPP wrote it is not reported. The query is compared
        exactly, apart from line endings, trailing space on a line and blank lines around it, because query language is
        case sensitive. Anything CIPP cannot read is No Data or a configuration error, never a missing rule.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Reference = "$($Item.Variables.defenderDetectionRuleTemplate.value ?? $Item.Variables.defenderDetectionRuleTemplate)"
    if ([string]::IsNullOrWhiteSpace($Reference)) { return @{ Current = $null; ConfigError = $true } }

    $Table = Get-CippTable -tablename 'templates'
    $Stored = $null
    $Others = [System.Collections.Generic.List[object]]::new()
    foreach ($Row in (Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'DefenderDetectionRuleTemplate'" -Property PartitionKey, RowKey, JSON)) {
        $Parsed = try { [CIPP.CippJson]::ConvertFromJson($Row.JSON, $null) } catch { $null }
        if ($Row.RowKey -eq $Reference) { $Stored = $Parsed }
        elseif ($Parsed) { $Others.Add(@{ Id = $Row.RowKey; Template = $Parsed }) }
    }
    if ($Stored -isnot [System.Management.Automation.PSCustomObject]) {
        return @{ Current = $null; ConfigError = $true; NoDataReason = 'the selected Defender custom detection template no longer exists or cannot be read. Pick the template again in the baseline.' }
    }
    try {
        $Template = Resolve-CIPPDefenderDetectionRuleTemplate -Template $Stored
    } catch [System.ArgumentException] {
        return @{ Current = $null; ConfigError = $true; NoDataReason = "the Defender custom detection template '$($Stored.displayName)' cannot be used. $($_.Exception.Message)" }
    }
    $Name = $Template.displayName

    $Twins = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Other in $Others) {
        if ([string]::Equals("$($Other.Template.displayName)".TrimEnd(), $Name, [System.StringComparison]::OrdinalIgnoreCase) -or
            [string]::Equals("$($Other.Template.alertTitle)".TrimEnd(), $Template.alertTitle, [System.StringComparison]::OrdinalIgnoreCase)) {
            $null = $Twins.Add($Other.Id)
        }
    }
    if ($Twins.Count -gt 0) {
        foreach ($WorkItem in @(Get-CIPPBaselineWorkItems -TenantFilter $TenantFilter)) {
            if ($WorkItem.BaseName -ne 'DefenderDetectionRuleTemplate') { continue }
            $Applied = $WorkItem.Variables.defenderDetectionRuleTemplate
            if ($Twins.Contains("$($Applied.value ?? $Applied)")) {
                return @{ Current = $null; ConfigError = $true; NoDataReason = "another Defender custom detection template in the baselines of $TenantFilter has the same name or alert title as '$Name', so nothing was written. Change one of them." }
            }
        }
    }

    $RuleId = "cipp-$Reference".ToLowerInvariant()
    # Only this template's rule is parsed in full; every other row is read for a name or title clash.
    $Fields = [string[]]@('id', 'displayName', 'alertTitle')
    $Count = $null
    $Read = 0
    $Existing = $null
    $Clash = $null
    foreach ($Row in (Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderDetectionRules')) {
        if ($Row.RowKey -eq 'DefenderDetectionRules-Count') {
            if ($null -ne $Row.DataCount) { $Count = [int]$Row.DataCount }
            continue
        }
        $Rule = try { [CIPP.CippJson]::ConvertFromJson($Row.Data, $Fields) } catch { $null }
        if ($Rule -isnot [System.Management.Automation.PSCustomObject] -or -not $Rule.id) {
            return @{ Current = $null; NoDataReason = "a stored custom detection of $TenantFilter cannot be read, so nothing was compared. Sync the Defender Custom Detections data." }
        }
        if ($null -eq $Rule.PSObject.Properties['alertTitle']) {
            return @{ Current = $null; NoDataReason = "the stored custom detections of $TenantFilter were collected before CIPP kept what this standard compares. Sync the Defender Custom Detections data." }
        }
        $Read++
        if ([string]::Equals($Rule.id, $RuleId, [System.StringComparison]::OrdinalIgnoreCase)) {
            $Existing = [CIPP.CippJson]::ConvertFromJson($Row.Data, $null)
        } elseif ($Clash) {
            continue
        } elseif ([string]::Equals("$($Rule.displayName)".TrimEnd(), $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
            $Clash = "'$($Rule.displayName)' has the same name"
        } elseif ([string]::Equals("$($Rule.alertTitle)".TrimEnd(), $Template.alertTitle, [System.StringComparison]::OrdinalIgnoreCase)) {
            $Clash = "'$($Rule.displayName)' has the same alert title"
        }
    }
    if ($null -eq $Count) {
        return @{ Current = $null; NoDataReason = "CIPP has not read the custom detections of $TenantFilter. Sync the Defender Custom Detections data; if that fails, refresh the tenant's permissions (CPV). A new permission can take up to an hour to work." }
    }
    if ($Count -ne $Read) {
        return @{ Current = $null; NoDataReason = "the stored custom detections of $TenantFilter are incomplete ($Read of $Count), so nothing was compared. Sync the Defender Custom Detections data." }
    }

    $Entry = $null
    $Plan = $null
    if ($Clash) {
        $Entry = [ordered]@{ Name = $Name; State = 'Conflict'; Reason = "Another rule in $TenantFilter, $Clash, so CIPP writes nothing for this template. Change that rule's name and alert title or remove it, or change the template." }
    } elseif (-not $Existing) {
        # Microsoft's list can leave out a re-created rule for an hour or more, so the check that follows a write trusts the write.
        $ResultTable = Get-CippTable -tablename 'BaselineAlignment'
        $Filter = "PartitionKey eq '$(ConvertTo-CIPPODataFilterValue -Value $TenantFilter)' and RowKey eq '$(ConvertTo-CIPPODataFilterValue -Value ($Item.Standard -replace '#', '~'))'"
        $LastResult = Get-CIPPAzDataTableEntity @ResultTable -Filter $Filter -Property PartitionKey, RowKey, PendingVerification, LastRemediated, Inheritance
        $JustWritten = $LastResult.PendingVerification -eq $true -and [int64]$LastResult.LastRemediated -gt [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 3600 -and
            @([CIPP.CippJson]::ConvertFromJson($LastResult.Inheritance, $null)).Where({ $_.effective -and ($_.value.defenderDetectionRuleTemplate.value ?? $_.value.defenderDetectionRuleTemplate) -eq $Reference }).Count -gt 0
        if (-not $JustWritten) {
            $Entry = [ordered]@{ Name = $Name; State = 'Missing' }
            $Plan = [pscustomobject]@{ method = 'POST'; ruleId = $RuleId; template = $Template; clearDeviceScope = $false }
        }
    } else {
        $Sides = foreach ($Source in $Template, $Existing) {
            $Parts = ConvertTo-CIPPDefenderAlertContent -Tactics $Source.tactics -EntityMappings $Source.entityMappings -CustomDetails $Source.customDetails

            $Tactics = [System.Collections.Generic.List[string]]::new()
            foreach ($Tactic in $Parts.tactics) {
                $Ids = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                foreach ($Technique in $Tactic.techniques) {
                    $null = $Ids.Add($Technique.technique)
                    foreach ($Sub in $Technique.subTechniques) { $null = $Ids.Add($Sub) }
                }
                $Tactics.Add("$($Tactic.tactic):$($Ids -join ',')")
            }
            $Tactics.Sort([System.StringComparer]::Ordinal)

            $Mappings = [System.Collections.Generic.List[string]]::new()
            foreach ($Type in $Parts.entityMappings.PSObject.Properties) {
                foreach ($Mapped in $Type.Value) {
                    $Pairs = [System.Collections.Generic.List[string]]::new()
                    foreach ($Identifier in $Mapped.PSObject.Properties) { $Pairs.Add("$($Identifier.Name)=$($Identifier.Value)") }
                    $Pairs.Sort([System.StringComparer]::Ordinal)
                    $Mappings.Add("$($Type.Name):$($Pairs -join "`0")")
                }
            }
            $Mappings.Sort([System.StringComparer]::Ordinal)

            $Details = [System.Collections.Generic.List[string]]::new()
            foreach ($Detail in $Parts.customDetails.PSObject.Properties) { $Details.Add("$($Detail.Name)=$($Detail.Value)") }
            $Details.Sort([System.StringComparer]::Ordinal)

            $Frequency = try { [System.Xml.XmlConvert]::ToTimeSpan("$($Source.frequency)").Ticks } catch { "$($Source.frequency)" }

            [ordered]@{
                'query'                  = [regex]::Replace("$($Source.queryText)".TrimStart([char]0xFEFF), '(?m)[^\S\n]+$', '').Trim("`n")
                'how often it runs'      = "$Frequency"
                'severity'               = "$($Source.severity)"
                'name'                   = "$($Source.displayName)".TrimEnd()
                'alert title'            = "$($Source.alertTitle)".TrimEnd()
                'alert description'      = "$($Source.alertDescription)".TrimEnd()
                'recommended actions'    = "$($Source.recommendedActions)".TrimEnd()
                'tactics and techniques' = $Tactics -join '|'
                'entity mappings'        = $Mappings -join '|'
                'custom details'         = $Details -join '|'
            }
        }
        $Fields = [System.Collections.Generic.List[string]]::new()
        foreach ($Part in $Sides[0].Keys) {
            # A change cannot remove custom details, so they count only when the template has some.
            if ($Part -eq 'custom details' -and -not $Sides[0][$Part]) { continue }
            # -cne would skip invisible characters, which the query language does not.
            if (-not [string]::Equals($Sides[0][$Part], $Sides[1][$Part], [System.StringComparison]::Ordinal)) { $Fields.Add($Part) }
        }
        if ($Existing.automatedActionNames) { $Fields.Add('response actions') }
        if ($Existing.deviceGroups) { $Fields.Add('device scope') }

        $Stopped = $false
        if ($Existing.status -eq 'autoDisabled') {
            if ($Fields.Count) { $Fields.Add('switched off by Microsoft') } else { $Stopped = $true }
        } elseif ($Existing.status -ne 'enabled') {
            $Fields.Add('switched off')
        }

        if ($Stopped) {
            $Entry = [ordered]@{ Name = $Name; State = 'Switched off by Microsoft'; Reason = 'Microsoft switched this rule off and it still matches the template, so CIPP leaves it off. See why in the Defender portal, then fix the template: CIPP updates the rule and switches it on again.' }
        } elseif ($Fields.Count) {
            $Entry = [ordered]@{ Name = $Name; State = 'Drift'; Fields = $Fields.ToArray() }
            $Plan = [pscustomobject]@{ method = 'PATCH'; ruleId = $Existing.id; template = $Template; clearDeviceScope = [bool]$Existing.deviceGroups }
        }
    }

    $Current = [PSCustomObject]@{ nonCompliantDetectionRules = @(if ($Entry) { [PSCustomObject]$Entry }) }
    # Carried for the executor, not graded.
    $Current.PSObject.Properties.Add([psnoteproperty]::new('remediation', $Plan))

    @{
        Expected = [PSCustomObject]@{ nonCompliantDetectionRules = @() }
        Current  = $Current
    }
}
