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
    }
    # A policy that references a location created seconds ago is refused as "does not exist".
    if ($Created -gt 0) { Start-Sleep -Seconds 15 }

    $Block = @($State.Locations.Where({ -not $_.Exclude }))
    $Exclude = @($State.Locations.Where({ $_.Exclude }))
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
    $null = New-CIPPCAPolicy -RawJSON $Policy -TenantFilter $TenantFilter -State 'enabled' -Overwrite $true -ReplacePattern 'none' -APIName 'Baselines'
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
