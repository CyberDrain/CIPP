function Get-CIPPBaselineCopilotAIProvidersState {
    <#
    .SYNOPSIS
        Prepare hook for CopilotAIProviders.
    .DESCRIPTION
        Grades only the configured settings. The EU-only hosting setting, and a provider Microsoft does not offer the
        tenant, grade as notApplicable on both sides, so a mixed baseline does not drift there. Specific groups grade
        as aligned only when the provider is limited to exactly the named groups.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Expected = [ordered]@{}
    foreach ($Key in @((Get-CIPPCopilotAIProviderCatalog).Key) + 'anthropicHosting') {
        $Value = "$($Item.Variables.$Key.value ?? $Item.Variables.$Key)"
        if ($Value) { $Expected[$Key] = $Value }
    }
    if ($Expected.Count -eq 0) { return @{ Current = $null; NoDataReason = 'no settings are configured'; ConfigError = $true } }

    $GroupNames = @{}
    foreach ($Key in @($Expected.Keys)) {
        if ($Expected[$Key] -ne 'selectedGroups') { continue }
        $GroupNames[$Key] = @(foreach ($Name in "$($Item.Variables."$($Key)Groups")".Split(',')) { if ($Name.Trim()) { $Name.Trim() } })
        if ($GroupNames[$Key].Count -eq 0) { return @{ Current = $null; NoDataReason = "no groups are named for $Key"; ConfigError = $true } }
    }

    $State = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'CopilotAIProviders')[0]
    if (-not $State) { return @{ Current = $null } }

    $Lookup = $null
    if ($GroupNames.Count -gt 0) {
        $Lookup = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind Group -Reference @($GroupNames.Values | ForEach-Object { $_ })
        if ($Lookup.Reason) { return @{ Current = $null; NoDataReason = $Lookup.Reason; ConfigError = $Lookup.Failed.Count -eq 0 } }
    }

    $Current = [ordered]@{}
    $Changes = @{}
    $Groups = @{}
    foreach ($Key in @($Expected.Keys)) {
        $Current[$Key] = "$($State.$Key)"
        if ($Current[$Key] -eq 'notApplicable') { $Expected[$Key] = 'notApplicable'; continue }
        if ($Expected[$Key] -eq 'selectedGroups') {
            $WantedIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $Wanted = @(foreach ($Name in $GroupNames[$Key]) { foreach ($Group in $Lookup.Matches[$Name]) { if ($WantedIds.Add("$($Group.id)")) { $Group } } })
            $Entities = @($State."$($Key)Entities")
            $Exact = $Current[$Key] -eq 'selectedUsers' -and $Entities.Count -eq $WantedIds.Count -and
                @($Entities.Where({ $_.entityType -eq 'Group' -and $WantedIds.Contains("$($_.entityId)") })).Count -eq $WantedIds.Count
            if ($Exact) { $Current[$Key] = 'selectedGroups' } else { $Groups[$Key] = $Wanted }
        }
        if ($Current[$Key] -ne $Expected[$Key]) { $Changes[$Key] = $Expected[$Key] }
    }
    # Carried for the executor; only Expected's keys are graded.
    $Current.changes = $Changes
    $Current.groups = $Groups

    @{ Expected = [PSCustomObject]$Expected; Current = [PSCustomObject]$Current }
}
