function Get-CIPPDefenderPortalHost {
    <#
    .SYNOPSIS
        Lists the regional Microsoft Defender portal hosts in the order to try them for a tenant.
    .DESCRIPTION
        Returns every known regional host. The hosts of the tenant's likely region, taken from the
        organisation's countryLetterCode, come first. If the country cannot be read the list order is used.
    .PARAMETER TenantFilter
        The tenant domain or ID.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    # All known regional provisioning endpoints
    $AllEndpoints = @(
        'mde-rsp-apiportal-prd-eus.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-eus3.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-cus.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-cus3.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-weu.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-weu3.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-neu.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-neu3.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-uks.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-ukw.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-aue.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-aus.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-aec0a.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-aen0a.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-ins0a.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-inc0a.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-sww0a.securitycenter.windows.com'
        'mde-rsp-apiportal-prd-swn0a.securitycenter.windows.com'
    )

    # Country code -> likely regional endpoint prefixes (used to prioritize, not restrict)
    $RegionPriority = @{
        'US' = @('eus', 'eus3', 'cus', 'cus3')
        'CA' = @('eus', 'eus3', 'cus', 'cus3')
        'GB' = @('uks', 'ukw')
        'AU' = @('aue', 'aus', 'aec0a', 'aen0a')
        'IN' = @('ins0a', 'inc0a')
        'SE' = @('sww0a', 'swn0a')
        'DE' = @('weu', 'weu3')
        'FR' = @('weu', 'weu3')
        'NL' = @('weu', 'weu3')
        'BE' = @('weu', 'weu3')
        'AT' = @('weu', 'weu3')
        'CH' = @('weu', 'weu3')
        'IE' = @('neu', 'neu3')
        'FI' = @('neu', 'neu3')
        'NO' = @('neu', 'neu3')
        'DK' = @('neu', 'neu3')
    }

    # Build a prioritized endpoint list based on tenant country
    $PrioritizedEndpoints = [System.Collections.Generic.List[string]]::new()
    try {
        $OrgInfo = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/organization' -tenantid $TenantFilter
        $CountryCode = $OrgInfo.countryLetterCode
        if ($CountryCode -and $RegionPriority.ContainsKey($CountryCode)) {
            $PrefixHints = $RegionPriority[$CountryCode]
            foreach ($endpoint in $AllEndpoints) {
                foreach ($prefix in $PrefixHints) {
                    if ($endpoint -like "*-prd-$prefix.*") {
                        $PrioritizedEndpoints.Add($endpoint)
                        break
                    }
                }
            }
        }
        Write-Information "Defender portal hosts for $TenantFilter (country: $CountryCode): prioritized $($PrioritizedEndpoints.Count) regional endpoint(s)"
    } catch {
        Write-Information "Could not retrieve org country for $TenantFilter - will try all endpoints"
    }

    # Append remaining endpoints that weren't already prioritized
    foreach ($endpoint in $AllEndpoints) {
        if ($endpoint -notin $PrioritizedEndpoints) {
            $PrioritizedEndpoints.Add($endpoint)
        }
    }

    $PrioritizedEndpoints.ToArray()
}
