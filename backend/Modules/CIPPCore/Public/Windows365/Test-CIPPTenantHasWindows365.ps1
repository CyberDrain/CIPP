function Test-CIPPTenantHasWindows365 {
    <#
    .SYNOPSIS
        Whether a tenant has a Windows 365 licence. Microsoft refuses Cloud PC requests from tenants without one.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory = $true)][string]$TenantFilter)

    # Windows 365 service plans all start with CPC_; some names end in a zero-width space, so match the prefix.
    $Capabilities = Get-CIPPTenantCapabilities -TenantFilter $TenantFilter
    foreach ($Plan in $Capabilities.PSObject.Properties) {
        if ($Plan.Name.StartsWith('CPC_')) { return $true }
    }
    return $false
}
