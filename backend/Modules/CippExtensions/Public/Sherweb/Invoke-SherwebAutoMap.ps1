function Invoke-SherwebAutoMap {
    <#
    .SYNOPSIS
        Auto-maps CIPP tenants to Sherweb customers by exact customer name, then by Microsoft tenant ID
    .DESCRIPTION
        A tenant is matched to the unmapped Sherweb customer whose name exactly matches its display name.
        Tenants left over are matched on the tenant ID Sherweb holds in each customer's platform details,
        which costs two API calls per customer and is skipped with -NameOnly.
        Existing mappings are never overwritten. Runs queued from the mapping page and, name only, from the extension timer.
    .PARAMETER CIPPMapping
        The CippMapping table context from Get-CIPPTable
    .PARAMETER NameOnly
        Only match on exact customer name
    #>
    [CmdletBinding()]
    param (
        $CIPPMapping,
        [switch]$NameOnly
    )

    try {
        $AuthHeader = Get-SherwebAuthentication
        $Customers = @((Invoke-RestMethod -Uri 'https://api.sherweb.com/service-provider/v1/customers' -Method GET -Headers $AuthHeader).items)
    } catch {
        $Message = if ($_.ErrorDetails.Message) { Get-NormalizedError -Message $_.ErrorDetails.Message } else { $_.Exception.Message }
        return "Could not get Sherweb customers: $Message"
    }

    $ExistingMappings = @(Get-ExtensionMapping -Extension 'Sherweb')
    $MappedTenantIds = [System.Collections.Generic.HashSet[string]]::new([string[]]@($ExistingMappings.RowKey), [System.StringComparer]::OrdinalIgnoreCase)
    $MappedCustomerIds = [System.Collections.Generic.HashSet[string]]::new([string[]]@($ExistingMappings.IntegrationId), [System.StringComparer]::OrdinalIgnoreCase)

    $CustomersByName = @{}
    foreach ($Customer in $Customers) {
        $Name = "$($Customer.displayName)".Trim()
        if (!$Name -or $MappedCustomerIds.Contains("$($Customer.id)")) { continue }
        if (!$CustomersByName.ContainsKey($Name)) { $CustomersByName[$Name] = [System.Collections.Generic.List[object]]::new() }
        $CustomersByName[$Name].Add($Customer)
    }

    $UnmappedTenants = @(Get-Tenants -IncludeErrors).Where({ !$MappedTenantIds.Contains("$($_.customerId)") })
    $TenantNameCount = @{}
    foreach ($Tenant in $UnmappedTenants) { $TenantNameCount["$($Tenant.displayName)".Trim()]++ }

    $NewMappings = [System.Collections.Generic.List[object]]::new()
    $PendingById = @{}
    foreach ($Tenant in $UnmappedTenants) {
        $Name = "$($Tenant.displayName)".Trim()
        $NameMatches = $CustomersByName[$Name]
        if ($NameMatches.Count -eq 1 -and $TenantNameCount[$Name] -eq 1) {
            $NewMappings.Add(@{ Tenant = $Tenant; Customer = $NameMatches[0]; MatchType = 'customer name' })
            [void]$MappedCustomerIds.Add("$($NameMatches[0].id)")
        } else {
            $PendingById["$($Tenant.customerId)"] = $Tenant
        }
    }

    $CustomersByTenantId = @{}
    $LookupErrors = 0
    if (!$NameOnly -and $PendingById.Count -gt 0) {
        $Checked = 0
        foreach ($Customer in $Customers) {
            if ($MappedCustomerIds.Contains("$($Customer.id)")) { continue }
            # Sherweb allows 100 requests a minute; two per customer here
            if ($Checked -gt 0) { Start-Sleep -Milliseconds 1500 }
            if ($Checked -gt 0 -and $Checked % 100 -eq 0) { $AuthHeader = Get-SherwebAuthentication }
            $Checked++
            try {
                $BaseUri = "https://api.sherweb.com/service-provider/v1/customers/$($Customer.id)"
                $Platforms = (Invoke-RestMethod -Uri "$BaseUri/platforms-configurations/" -Method GET -Headers $AuthHeader).configuredPlatforms
                foreach ($Platform in $Platforms) {
                    $SherwebTenantId = "$((Invoke-RestMethod -Uri "$BaseUri/platforms/$($Platform.id)/details" -Method GET -Headers $AuthHeader).platformDetails.details.TenantId)"
                    if (!$SherwebTenantId -or !$PendingById.ContainsKey($SherwebTenantId)) { continue }
                    if (!$CustomersByTenantId.ContainsKey($SherwebTenantId)) { $CustomersByTenantId[$SherwebTenantId] = [System.Collections.Generic.List[object]]::new() }
                    $CustomersByTenantId[$SherwebTenantId].Add($Customer)
                }
            } catch {
                $LookupErrors++
            }
        }
    }

    $Unmatched = 0
    $Ambiguous = [System.Collections.Generic.List[string]]::new()
    foreach ($Tenant in $PendingById.Values) {
        $IdMatches = $CustomersByTenantId["$($Tenant.customerId)"]
        $NameMatches = $CustomersByName["$($Tenant.displayName)".Trim()]
        if ($IdMatches.Count -eq 1) {
            $NewMappings.Add(@{ Tenant = $Tenant; Customer = $IdMatches[0]; MatchType = 'tenant ID' })
        } elseif ($IdMatches.Count -gt 1) {
            $Ambiguous.Add("$($Tenant.displayName) (tenant ID on $($IdMatches.Count) customers)")
        } elseif ($NameMatches.Count -gt 0) {
            $Ambiguous.Add("$($Tenant.displayName) (name shared by several tenants or customers)")
        } else {
            $Unmatched++
        }
    }

    foreach ($Match in $NewMappings) {
        $AddObject = @{
            PartitionKey    = 'SherwebMapping'
            RowKey          = "$($Match.Tenant.customerId)"
            IntegrationId   = "$($Match.Customer.id)"
            IntegrationName = "$($Match.Customer.displayName)"
        }
        Add-CIPPAzDataTableEntity @CIPPMapping -Entity $AddObject -Force
        Write-LogMessage -API 'SherwebAutoMap' -tenant $Match.Tenant.defaultDomainName -message "Mapped $($Match.Tenant.displayName) to Sherweb customer $($Match.Customer.displayName) by $($Match.MatchType) match" -Sev 'Info'
    }

    $Notes = @(
        if ($Ambiguous.Count -gt 0) { "Skipped as ambiguous: $($Ambiguous -join '; ')." }
        if ($LookupErrors -gt 0) { "Could not read the platform details of $LookupErrors Sherweb customer(s)." }
    ) -join ' '
    $Result = "AutoMap complete: $($NewMappings.Count) new tenant mapping(s) added, $($NewMappings.Count + $ExistingMappings.Count) tenant(s) mapped in total, $Unmatched unmatched. $Notes".Trim()
    if ($NewMappings.Count -gt 0) { Register-CIPPExtensionScheduledTasks }
    if ($NewMappings.Count -gt 0 -or !$NameOnly) { Write-LogMessage -API 'SherwebAutoMap' -message $Result -Sev 'Info' }
    return $Result
}
