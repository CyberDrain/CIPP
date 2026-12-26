function Enable-CIPPMDEConnector {
    <#
    .SYNOPSIS
        Provisions the Microsoft Defender for Endpoint Intune connector for a tenant.
    .DESCRIPTION
        Checks whether the MDE mobile threat defense connector (partnerState) is already 'available' or 'enabled'.
        If not, including when the tenant has no connector yet, iterates through regional MDE API portal
        endpoints until one succeeds, then verifies the connector state afterwards. Endpoints are ordered so
        that the tenant's likely region (based on org countryLetterCode) is tried first.
    .PARAMETER TenantFilter
        The tenant domain or ID to provision the connector for.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    # Check current connector state
    try {
        $ConnectorState = Get-CIPPMDEConnector -TenantFilter $TenantFilter
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'MDEConnector' -tenant $TenantFilter -message "Failed to retrieve MDE connector state. Error: $($ErrorMessage.NormalizedError)" -Sev Error -LogData $ErrorMessage
        throw "Failed to retrieve MDE connector state for $TenantFilter. Error: $($ErrorMessage.NormalizedError)"
    }

    if ($ConnectorState.partnerState -in @('available', 'enabled')) {
        Write-LogMessage -API 'MDEConnector' -tenant $TenantFilter -message 'MDE Intune connector is already in available state.' -Sev Info
        return [PSCustomObject]@{
            Success      = $true
            AlreadyDone  = $true
            PartnerState = $ConnectorState.partnerState
        }
    }

    $PrioritizedEndpoints = Get-CIPPDefenderPortalHost -TenantFilter $TenantFilter

    # Try each endpoint until one succeeds
    $ProvisionBody = '{"timeout":60000}'
    $ProvisionScope = 'https://api.securitycenter.windows.com/.default'
    $SuccessfulEndpoint = $null

    $LastError = $null
    foreach ($endpoint in $PrioritizedEndpoints) {
        # Each host that does not answer would otherwise hold the run for 100 seconds, past the task limit.
        if (-not (Test-Connection -TargetName $endpoint -TcpPort 443 -TimeoutSeconds 5 -Quiet)) {
            Write-Information "Endpoint $endpoint did not accept a connection"
            continue
        }
        $ProvisionUri = "https://$endpoint/api/cloud/portal/onboarding/intune/provision"
        try {
            Write-Information "Attempting MDE provisioning for $TenantFilter via $endpoint"
            $null = New-GraphPOSTRequest -uri $ProvisionUri -tenantid $TenantFilter -body $ProvisionBody -scope $ProvisionScope
            $SuccessfulEndpoint = $endpoint
            Write-LogMessage -API 'MDEConnector' -tenant $TenantFilter -message "MDE Intune connector provisioned successfully via $endpoint" -Sev Info
            break
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            Write-Information "Endpoint $endpoint failed for $TenantFilter`: $($ErrorMessage.NormalizedError)"
            $LastError = $ErrorMessage.NormalizedError
        }
    }

    if (-not $SuccessfulEndpoint) {
        $Reason = $LastError ? "The last error was: $LastError" : 'None of them accepted a connection from this CIPP server.'
        $Msg = "Failed to provision MDE Intune connector for $TenantFilter - all regional endpoints were unsuccessful. $Reason You can turn on the Intune connection in the Microsoft Defender portal instead (Settings > Endpoints > Advanced features)."
        Write-LogMessage -API 'MDEConnector' -tenant $TenantFilter -message $Msg -Sev Error
        throw $Msg
    }

    # Verify the connector state after provisioning
    try {
        $UpdatedState = Get-CIPPMDEConnector -TenantFilter $TenantFilter
    } catch {
        $UpdatedState = $null
    }

    $Success = $UpdatedState.partnerState -in @('available', 'enabled')
    return [PSCustomObject]@{
        Success      = $Success
        AlreadyDone  = $false
        Endpoint     = $SuccessfulEndpoint
        PartnerState = $UpdatedState.partnerState
        ErrorMessage = if (-not $Success) { "The connection was requested, but Intune does not report it as up yet (connector state: $($UpdatedState.partnerState ?? 'none yet')). A new connection can take up to 15 minutes to show, so run this again later. If it stays this way, check the Intune connection in the Microsoft Defender portal." }
    }
}
