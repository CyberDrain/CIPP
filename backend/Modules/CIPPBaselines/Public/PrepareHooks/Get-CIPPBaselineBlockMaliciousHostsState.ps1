function Get-CIPPBaselineBlockMaliciousHostsState {
    <#
    .SYNOPSIS
        Prepare hook for BlockMaliciousHosts: whether the named locations match the selected block
        lists and the excluded IPs, and whether the Conditional Access policy blocks exactly those.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Item, $TenantFilter)

    $V = $Item.Variables
    $Lists = @($V.blockLists | ForEach-Object { "$($_.value ?? $_)".Trim() } | Where-Object { $_ })
    $ExcludeIPs = @($V.excludeIPs | ForEach-Object { "$($_.value ?? $_)".Trim() } | Where-Object { $_ })
    $UserRefs = @($V.excludeUsers | ForEach-Object { "$($_.value ?? $_)".Trim() } | Where-Object { $_ })
    if ($Lists.Count -eq 0) {
        return @{ Current = $null; NoDataReason = 'BlockMaliciousHosts: no block list is selected, so there is nothing to block.'; ConfigError = $true }
    }

    $TenantLocations = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'NamedLocations' -CollectorType 'ConditionalAccessPolicies')
    $Policies = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'ConditionalAccessPolicies')
    if ($Policies.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'ConditionalAccessPolicies')) {
        return @{ Current = $null }
    }

    try {
        $State = Get-CIPPBaselineMaliciousHostLocations -Lists $Lists -ExcludeIPs $ExcludeIPs -TenantLocations $TenantLocations
    } catch {
        return @{ Current = $null; NoDataReason = "$($_.Exception.Message)"; ConfigError = $true }
    }

    $Block = @($State.Locations.Where({ -not $_.Exclude }))
    $Exclude = @($State.Locations.Where({ $_.Exclude }))
    $Expected = [ordered]@{
        namedLocations = "$($Block.Count) of $($Block.Count) up to date (block lists $($State.ListVersion))"
        policy         = "Blocking $($Block.Count) named locations"
    }
    $Current = [ordered]@{
        namedLocations = "$(@($Block.Where({ $_.UpToDate })).Count) of $($Block.Count) up to date (block lists $($State.ListVersion))"
    }
    if ($Exclude.Count -gt 0) {
        $Expected.excludedLocation = 'Up to date'
        $Current.excludedLocation = if ($Exclude[0].UpToDate) { 'Up to date' } elseif ($Exclude[0].Id) { 'Holds different IPs' } else { 'Not created' }
    }

    try {
        $Policy = Get-CIPPCAPolicyByName -Policies $Policies -DisplayName 'CIPP: Block known malicious hosts'
    } catch [System.ArgumentException] {
        return @{ Current = $null; NoDataReason = $_.Exception.Message }
    }
    $Current.policy = if (-not $Policy) {
        'Not deployed'
    } else {
        $Included = [System.Collections.Generic.HashSet[string]]::new([string[]]@(@($Policy.conditions.locations.includeLocations).Where({ $_ })))
        $Excluded = @(@($Policy.conditions.locations.excludeLocations).Where({ $_ }))
        $PolicyMatches = $Policy.state -eq 'enabled' -and @($Policy.grantControls.builtInControls) -contains 'block' -and
        $Included.Count -eq $Block.Count -and @($Block.Where({ -not $_.Id -or -not $Included.Contains($_.Id) })).Count -eq 0 -and
        $Excluded.Count -eq $Exclude.Count -and ($Exclude.Count -eq 0 -or $Excluded[0] -eq $Exclude[0].Id)
        if ($PolicyMatches) { $Expected.policy } else { 'Deployed with different settings or locations' }
    }

    if ($UserRefs.Count -gt 0) {
        $UserLookup = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind User -Reference $UserRefs
        if ($UserLookup.Failed.Count -gt 0) { return @{ Current = $null; NoDataReason = "BlockMaliciousHosts: $($UserLookup.Reason)" } }
        $ExcludedUsers = @($Policy.conditions.users.excludeUsers)
        $Missing = 0
        foreach ($Ref in $UserRefs) {
            $Id = $null
            foreach ($User in $UserLookup.Matches[$Ref]) { $Id = $User.id; break }
            if (-not $Id -or $ExcludedUsers -notcontains $Id) { $Missing++ }
        }
        $Expected.breakGlassAccounts = "$($UserRefs.Count) of $($UserRefs.Count) excluded"
        $Current.breakGlassAccounts = "$($UserRefs.Count - $Missing) of $($UserRefs.Count) excluded"
    }

    @{
        Expected = [PSCustomObject]$Expected
        Current  = [PSCustomObject]$Current
    }
}
