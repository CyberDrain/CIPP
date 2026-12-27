function Invoke-HuduAutoMap {
    <#
    .SYNOPSIS
        Auto-maps CIPP tenants to Hudu companies through their HaloPSA client, then website domain, then exact company name
    .DESCRIPTION
        Hudu companies synced from HaloPSA carry the Halo client ID in their 'halo' integration. A tenant
        mapped to a Halo client in CIPP is matched to the Hudu company holding that client ID. Tenants
        without one are matched to the company owning the Hudu websites on the tenant's verified domains,
        then to a Hudu company whose name exactly matches the tenant display name.
        Existing mappings are never overwritten. Runs from the mapping page and from the extension timer.
    .PARAMETER CIPPMapping
        The CippMapping table context from Get-CIPPTable
    #>
    [CmdletBinding()]
    param (
        $CIPPMapping
    )

    $Table = Get-CIPPTable -TableName Extensionsconfig
    $Configuration = (Get-CIPPAzDataTableEntity @Table).config | ConvertFrom-Json -ErrorAction Stop
    if (!$Configuration.Hudu.BaseURL) {
        return 'Hudu is not configured. Configure the extension before running AutoMap.'
    }

    try {
        Connect-HuduAPI
        $Companies = @(Get-HuduCompanies)
        $Websites = @(Get-HuduWebsites)
    } catch {
        $Message = if ($_.ErrorDetails.Message) { Get-NormalizedError -Message $_.ErrorDetails.Message } else { $_.Exception.Message }
        return "Could not get Hudu companies and websites: $Message"
    }

    $CompaniesById = @{}
    $CompaniesByHaloId = @{}
    $CompaniesByName = @{}
    foreach ($Company in $Companies) {
        if ($Company.archived -eq $true) { continue }
        $CompaniesById["$($Company.id)"] = $Company
        foreach ($Integration in $Company.integrations) {
            if ($Integration.integrator_name -ne 'halo' -or !$Integration.sync_id) { continue }
            $HaloId = "$($Integration.sync_id)"
            if (!$CompaniesByHaloId.ContainsKey($HaloId)) { $CompaniesByHaloId[$HaloId] = [System.Collections.Generic.List[object]]::new() }
            $CompaniesByHaloId[$HaloId].Add($Company)
        }
        $Name = "$($Company.name)".Trim()
        if (!$Name) { continue }
        if (!$CompaniesByName.ContainsKey($Name)) { $CompaniesByName[$Name] = [System.Collections.Generic.List[object]]::new() }
        $CompaniesByName[$Name].Add($Company)
    }

    # Domain -> ids of the companies holding a website on it; websites are named like https://contoso.com
    $CompanyIdsByDomain = @{}
    foreach ($Website in $Websites) {
        $Domain = "$($Website.name)".Trim() -replace '^https?://' -replace '^www\.' -replace '[/:?#].*$'
        $CompanyId = "$($Website.company_id)"
        if (!$Domain -or !$CompaniesById.ContainsKey($CompanyId)) { continue }
        if (!$CompanyIdsByDomain.ContainsKey($Domain)) { $CompanyIdsByDomain[$Domain] = [System.Collections.Generic.HashSet[string]]::new() }
        [void]$CompanyIdsByDomain[$Domain].Add($CompanyId)
    }

    $HaloClientByTenant = @{}
    foreach ($HaloMapping in Get-ExtensionMapping -Extension 'Halo') {
        if ($HaloMapping.IntegrationId) { $HaloClientByTenant["$($HaloMapping.RowKey)"] = "$($HaloMapping.IntegrationId)" }
    }

    $Tenants = Get-Tenants -IncludeErrors
    $MappedTenantIds = [System.Collections.Generic.HashSet[string]]::new([string[]]@((Get-ExtensionMapping -Extension 'Hudu').RowKey), [System.StringComparer]::OrdinalIgnoreCase)

    $Matched = 0
    $AlreadyMapped = 0
    $Unmatched = 0
    $Ambiguous = [System.Collections.Generic.List[string]]::new()

    foreach ($Tenant in $Tenants) {
        if ($MappedTenantIds.Contains("$($Tenant.customerId)")) {
            $AlreadyMapped++
            continue
        }

        $HaloId = $HaloClientByTenant["$($Tenant.customerId)"]
        $HaloMatches = if ($HaloId) { $CompaniesByHaloId[$HaloId] }
        $NameMatches = $CompaniesByName["$($Tenant.displayName)".Trim()]

        $DomainMatches = [System.Collections.Generic.HashSet[string]]::new()
        if (!$HaloMatches -and $CompanyIdsByDomain.Count -gt 0) {
            $CachedDomains = try { @(New-CIPPDbRequest -TenantFilter $Tenant.defaultDomainName -Type 'Domains' -Fields 'id', 'isVerified').Where({ $_.isVerified }).id } catch { $null }
            foreach ($Domain in @($Tenant.defaultDomainName; $Tenant.initialDomainName; $CachedDomains)) {
                if (!$Domain) { continue }
                foreach ($CompanyId in $CompanyIdsByDomain["$Domain"]) { [void]$DomainMatches.Add($CompanyId) }
            }
        }

        if ($HaloMatches.Count -gt 1) {
            $Ambiguous.Add("$($Tenant.displayName) (HaloPSA client $HaloId on $($HaloMatches.Count) companies)")
            continue
        } elseif ($HaloMatches.Count -eq 1) {
            $Company = $HaloMatches[0]
            $MatchType = 'HaloPSA client'
        } elseif ($DomainMatches.Count -gt 1) {
            $Ambiguous.Add("$($Tenant.displayName) (domains on websites of $($DomainMatches.Count) companies)")
            continue
        } elseif ($DomainMatches.Count -eq 1) {
            $Company = $CompaniesById[@($DomainMatches)[0]]
            $MatchType = 'website domain'
        } elseif ($NameMatches.Count -gt 1) {
            $Ambiguous.Add("$($Tenant.displayName) (name shared by $($NameMatches.Count) companies)")
            continue
        } elseif ($NameMatches.Count -eq 1) {
            $Company = $NameMatches[0]
            $MatchType = 'company name'
        } else {
            $Unmatched++
            continue
        }

        $AddObject = @{
            PartitionKey    = 'HuduMapping'
            RowKey          = "$($Tenant.customerId)"
            IntegrationId   = "$($Company.id)"
            IntegrationName = "$($Company.name)"
            SyncPasswords   = $true
        }
        Add-CIPPAzDataTableEntity @CIPPMapping -Entity $AddObject -Force
        Write-LogMessage -API 'HuduAutoMap' -tenant $Tenant.defaultDomainName -message "Mapped $($Tenant.displayName) to Hudu company $($Company.name) by $MatchType match" -Sev 'Info'
        $Matched++
    }

    $Notes = if ($Ambiguous.Count -gt 0) { "Skipped as ambiguous: $($Ambiguous -join '; ')." }
    if ($Matched -gt 0) {
        Register-CIPPExtensionScheduledTasks
        Write-LogMessage -API 'HuduAutoMap' -message "AutoMap complete: $Matched tenant(s) mapped, $AlreadyMapped already mapped, $($Ambiguous.Count) skipped as ambiguous, $Unmatched with no matching Hudu company" -Sev 'Info'
    }
    return "AutoMap complete: $Matched new tenant mapping(s) added, $($Matched + $AlreadyMapped) tenant(s) mapped in total, $Unmatched unmatched. $Notes".Trim()
}
