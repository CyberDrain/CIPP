function Get-CIPPDefenderWebFilteringPolicy {
    <#
    .SYNOPSIS
        Reads a tenant's Defender web content filtering policies from the regional Defender portal.
    .DESCRIPTION
        Tries the host CIPP stored last time, then the hosts of the tenant's likely region, then the rest.
        The first host that returns the policy list wins. Returns portalHost and policies (empty when the
        tenant has none). Throws when no host returns the list, and never returns an empty list for that.
    .PARAMETER TenantFilter
        The tenant domain or ID to read.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    $StoredHost = "$(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'DefenderWebFiltering')[0].portalHost)"
    $Connected = $false
    $LastAnswer = $null

    foreach ($Round in 'stored', 'all') {
        # The country lookup is only needed when the stored host no longer answers
        $PortalHosts = if ($Round -eq 'stored') { @($StoredHost).Where({ $_ }) } else { @(Get-CIPPDefenderPortalHost -TenantFilter $TenantFilter).Where({ $_ -ne $StoredHost }) }
        foreach ($PortalHost in $PortalHosts) {
            if (-not (Test-Connection -TargetName $PortalHost -TcpPort 443 -TimeoutSeconds 3 -Quiet)) { continue }
            $Connected = $true
            try {
                $Policies = @(New-GraphGetRequest -uri "https://$PortalHost/api/cloud/portal/webcategory/policies" -tenantid $TenantFilter -scope 'https://api.securitycenter.windows.com/.default' -noPagination $true).Where({ $_ })
            } catch {
                $LastAnswer = (Get-CippException -Exception $_).NormalizedError
                Write-Information "Defender host $PortalHost did not return the policies of $TenantFilter`: $LastAnswer"
                continue
            }
            # A page that is not the list (a sign-in page, for one) comes back as text
            if ($Policies.Where({ $null -eq $_.PSObject.Properties['PolicyName'] }, 'First').Count) {
                $LastAnswer = 'The answer was not a list of policies.'
                continue
            }
            return [pscustomobject]@{ portalHost = $PortalHost; policies = @($Policies) }
        }
    }

    if (-not $Connected) {
        throw "This CIPP server cannot reach Microsoft's Defender servers."
    }
    throw "Microsoft's Defender servers did not return this tenant's policies. If Defender was never set up on this tenant, open Assets > Devices in its Defender portal once and try again a day later. The last answer was: $LastAnswer"
}
