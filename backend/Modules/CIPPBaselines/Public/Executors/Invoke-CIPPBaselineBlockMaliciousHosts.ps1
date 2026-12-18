function Invoke-CIPPBaselineBlockMaliciousHosts {
    <#
    .SYNOPSIS
        BlockMaliciousHosts executor: creates or updates the named locations for the selected block
        lists and the excluded IPs, deploys the Conditional Access policy that blocks them, then
        removes the block locations of lists that are no longer selected.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Remediate, $TenantFilter, $Current)

    $Lists = @($Remediate.blockLists | ForEach-Object { "$($_.value ?? $_)".Trim() } | Where-Object { $_ })
    $ExcludeIPs = @($Remediate.excludeIPs | ForEach-Object { "$($_.value ?? $_)".Trim() } | Where-Object { $_ })
    if ($Lists.Count -eq 0) { throw 'No block list is selected, so there is nothing to block.' }

    $Uri = 'https://graph.microsoft.com/beta/identity/conditionalAccess/namedLocations'
    $TenantLocations = @(New-GraphGetRequest -uri "$Uri`?`$top=999" -tenantid $TenantFilter -AsApp $true)
    $State = Get-CIPPBaselineMaliciousHostLocations -Lists $Lists -ExcludeIPs $ExcludeIPs -TenantLocations $TenantLocations

    $Created = 0
    $Updated = 0
    foreach ($Location in $State.Locations) {
        if ($Location.UpToDate) { continue }
        $Body = @{
            '@odata.type' = '#microsoft.graph.ipNamedLocation'
            displayName   = $Location.Name
            isTrusted     = $false
            ipRanges      = @(foreach ($Range in $Location.Ranges) {
                    @{ '@odata.type' = if ($Range.Contains(':')) { '#microsoft.graph.iPv6CidrRange' } else { '#microsoft.graph.iPv4CidrRange' }; cidrAddress = $Range }
                })
        } | ConvertTo-Json -Depth 5 -Compress
        if ($Location.Id) {
            $null = New-GraphPostRequest -uri "$Uri/$($Location.Id)" -tenantid $TenantFilter -type PATCH -body $Body -AsApp $true
            $Updated++
        } else {
            $Location.Id = (New-GraphPostRequest -uri $Uri -tenantid $TenantFilter -type POST -body $Body -AsApp $true).id
            $Created++
        }
    }
    if ($Created -gt 0 -or $Updated -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Created $Created and updated $Updated named location(s) from block lists $($State.ListVersion)." -Sev 'Info'
        # Read the locations back until every one is there with its ranges: the policy must never go out without them.
        $Attempts = 0
        do {
            Start-Sleep -Seconds 10
            $Attempts++
            $TenantLocations = @(New-GraphGetRequest -uri "$Uri`?`$top=999" -tenantid $TenantFilter -AsApp $true)
            $State = Get-CIPPBaselineMaliciousHostLocations -Lists $Lists -ExcludeIPs $ExcludeIPs -TenantLocations $TenantLocations
            $Pending = @($State.Locations.Where({ -not $_.UpToDate }))
        } while ($Pending.Count -gt 0 -and $Attempts -lt 6)
        if ($Pending.Count -gt 0) {
            throw "$($Pending.Count) named location(s) were written but are not readable in the tenant yet, starting with '$($Pending[0].Name)'. The policy was not changed. Run the standard again in a few minutes."
        }
    }

    $Block = @($State.Locations.Where({ -not $_.Exclude }))
    $Exclude = @($State.Locations.Where({ $_.Exclude }))
    if (@($State.Locations.Where({ -not $_.Id })).Count -gt 0) { throw 'A named location has no id, so the policy was not changed. Run the standard again.' }
    $Policy = @{
        displayName   = 'CIPP: Block known malicious hosts'
        state         = 'enabled'
        conditions    = @{
            users          = @{ includeUsers = @('All'); excludeUsers = @(); includeGroups = @(); excludeGroups = @(); includeRoles = @(); excludeRoles = @() }
            applications   = @{ includeApplications = @('All'); excludeApplications = @(); includeUserActions = @() }
            locations      = @{ includeLocations = @(foreach ($Location in $Block) { $Location.Id }); excludeLocations = @(foreach ($Location in $Exclude) { $Location.Id }) }
            clientAppTypes = @('all')
        }
        grantControls = @{ operator = 'OR'; builtInControls = @('block') }
    } | ConvertTo-Json -Depth 10
    # Conditional Access can take longer than the read above to accept a new location (1040), and
    # treats a policy whose locations it cannot see yet as blocking everyone (1032).
    $Attempts = 0
    while ($true) {
        try {
            $null = New-CIPPCAPolicy -RawJSON $Policy -TenantFilter $TenantFilter -State 'enabled' -Overwrite $true -ReplacePattern 'none' -APIName 'Baselines'
            break
        } catch {
            $Attempts++
            if ($Attempts -ge 3 -or "$($_.Exception.Message)" -notmatch '\b10(32|40)\b') { throw }
            Start-Sleep -Seconds 20
        }
    }
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Deployed 'CIPP: Block known malicious hosts' blocking $($Block.Count) named location(s), with $($ExcludeIPs.Count) excluded IP range(s)." -Sev 'Info'

    foreach ($Old in $State.Leftover) {
        try {
            $null = New-GraphPostRequest -uri "$Uri/$($Old.id)" -tenantid $TenantFilter -type DELETE -AsApp $true
            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Removed the named location '$($Old.displayName)': its block list is no longer selected." -Sev 'Info'
        } catch {
            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Could not remove the named location '$($Old.displayName)': $($_.Exception.Message)" -Sev 'Warning'
        }
    }

    $Collector = Get-CIPPBaselineCommand -Name 'Set-CIPPDBCacheConditionalAccessPolicies'
    if ($Collector) {
        try { $null = & $Collector -TenantFilter $TenantFilter } catch { Write-Information "Baselines: ConditionalAccessPolicies cache refresh on $TenantFilter failed: $($_.Exception.Message)" }
    }
}
