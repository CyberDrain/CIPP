function Get-CIPPMDEConnector {
    <#
    .SYNOPSIS
        Reads the Microsoft Defender for Endpoint connector from Intune.
    .DESCRIPTION
        Returns nothing when the tenant has no connector (Graph answers 404: it was never connected).
        Every other failed read throws.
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

    # A bulk request returns the HTTP status; New-GraphGetRequest only throws the message
    $Response = New-GraphBulkRequest -tenantid $TenantFilter -Requests @(
        @{ id = 'connector'; method = 'GET'; url = 'deviceManagement/mobileThreatDefenseConnectors/fc780465-2017-40d4-a0c5-307022471b92' }
    )
    if ($Response.status -eq 404) { return }
    if ($Response.status -ne 200) {
        throw ($Response.body.error.message ?? "Microsoft Graph returned status $($Response.status) for the Defender connector.")
    }
    $Response.body | Select-Object -ExcludeProperty '@odata.context'
}
