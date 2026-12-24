function Set-CIPPDBCacheExoAutoLabelPolicies {
    <#
    .SYNOPSIS
        Caches Purview auto-labeling policies and their rules from the Security & Compliance endpoint (requires Information Protection for Office 365 - Premium, MIP_S_CLP2)

    .DESCRIPTION
        Calls Get-AutoSensitivityLabelPolicy and Get-AutoSensitivityLabelRule against the Security & Compliance endpoint and
        writes them into the CIPP database under Types 'ExoAutoLabelPolicies' and 'ExoAutoLabelRules'. Both reads must succeed
        before either type is written: a failed read leaves the cache as it was, so a cache holding policies without their
        rules never reads as "every rule is missing". A successful read that finds nothing records an empty set. A tenant without the plan records the empty set
        too; a service plan lookup that fails writes nothing.

        Known limit: Microsoft leaves a rule it cannot read (for example one that names a trainable classifier that no longer
        exists) out of the list read and names it only in a warning, so a policy can be cached with fewer rules than it has.

    .PARAMETER TenantFilter
        The tenant to cache auto-labeling policies for

    .PARAMETER QueueId
        The queue ID to update with total tasks (optional)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId
    )

    try {
        $Capabilities = Get-CIPPTenantCapabilities -TenantFilter $TenantFilter -ErrorAction Stop

        if ($Capabilities.MIP_S_CLP2 -ne $true) {
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Tenant does not have Information Protection for Office 365 - Premium (MIP_S_CLP2), skipping auto-labeling policies and recording an authoritative empty set' -sev Debug
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoAutoLabelPolicies' -Data @() -AddCount -ClearOnEmpty
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoAutoLabelRules' -Data @() -AddCount -ClearOnEmpty
            return
        }

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching auto-labeling policies and rules' -sev Debug

        $Tenant = @(Get-Tenants -TenantFilter $TenantFilter)[0]
        $PolicySelect = 'Name,Guid,Mode,ApplySensitivityLabel,OverwriteLabel,ApplySensitivityLabelOverwriteWorkloads,ExchangeLocation,ExchangeLocationException,OneDriveLocation,OneDriveLocationException,SharePointLocation,SharePointLocationException,ExchangeAdaptiveScopes,ExchangeAdaptiveScopesException,OneDriveAdaptiveScopes,OneDriveAdaptiveScopesException,SharePointAdaptiveScopes,SharePointAdaptiveScopesException,ExchangeSender,ExchangeSenderException,ExchangeSenderMemberOf,ExchangeSenderMemberOfException,PolicyRBACScopes,PolicyConstraints,OneDriveSharedBy,OneDriveSharedByMemberOf,ExceptIfOneDriveSharedBy,ExceptIfOneDriveSharedByMemberOf'
        $Policies = New-ExoRequest -TenantId $Tenant.customerId -cmdlet 'Get-AutoSensitivityLabelPolicy' -Compliance -Select $PolicySelect -ErrorAction Stop
        $Rules = New-ExoRequest -TenantId $Tenant.customerId -cmdlet 'Get-AutoSensitivityLabelRule' -Compliance -Select 'Name,Guid,ParentPolicyName,Policy,LogicalWorkload,Disabled,AdvancedRule' -ErrorAction Stop

        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoAutoLabelPolicies' -Data @(if ($Policies) { $Policies }) -AddCount -ClearOnEmpty
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoAutoLabelRules' -Data @(if ($Rules) { $Rules }) -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $(@($Policies).Where({ $_ }).Count) auto-labeling policies and $(@($Rules).Where({ $_ }).Count) rules" -sev Debug

    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache auto-labeling policies: $($ErrorMessage.NormalizedError)" -sev Warning -LogData $ErrorMessage
    }
}
