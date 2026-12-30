function Invoke-ListCSPsku {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Directory.Read
    .DESCRIPTION
        Lists available CSP SKUs and current subscriptions for a tenant via the enabled CSP integration (Sherweb or External CSP).
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    # Interact with query parameters or the body of the request.
    $TenantFilter = $Request.Query.tenantFilter
    $CurrentSkuOnly = $Request.Query.currentSkuOnly

    $Provider = try { Get-CIPPCSPProvider } catch { 'Sherweb' }
    try {
        if ($Provider -eq 'ExternalCSP') {
            $ExternalAction = if ($CurrentSkuOnly) { 'Subscriptions' } else { 'Catalog' }
            $GraphRequest = Invoke-ExternalCSPRequest -Action $ExternalAction -TenantFilter $TenantFilter
        } elseif ($CurrentSkuOnly) {
            $GraphRequest = Get-SherwebCurrentSubscription -TenantFilter $TenantFilter
        } else {
            $GraphRequest = Get-SherwebCatalog -TenantFilter $TenantFilter
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $Reason = $_.Exception.Message
        $GraphRequest = if ($Provider -eq 'ExternalCSP') {
            "Could not load CSP SKUs. $Reason"
        } elseif ($Reason -eq 'No Sherweb mapping found') {
            'This tenant is not mapped to a Sherweb customer. Map it under Integrations > Sherweb > Tenant Mapping.'
        } else {
            "Could not load SKUs from Sherweb. Check that the Sherweb integration is enabled and its credentials are valid. $Reason"
        }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return [HttpResponseContext]@{
        StatusCode = $StatusCode
        Body       = @($GraphRequest)
    }

}
