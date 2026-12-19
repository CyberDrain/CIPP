function Set-CIPPDBCacheAccessReviewDefinitions {
    <#
    .SYNOPSIS
        Caches access review schedule definitions for a tenant

    .PARAMETER TenantFilter
        The tenant to cache access review definitions for

    .PARAMETER QueueId
        The queue ID to update with total tasks (optional)

    .NOTES
        -AsApp is required: AccessReview.ReadWrite.All is an application permission on CIPP-SAM.
        https://learn.microsoft.com/graph/api/accessreviewset-list-definitions
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId
    )

    try {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching access review definitions' -sev Debug

        $Definitions = @(New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/identityGovernance/accessReviews/definitions?$top=100' -tenantid $TenantFilter -AsApp $true)
        if ($Definitions.Count -gt 0) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'AccessReviewDefinitions' -Data $Definitions -AddCount
        } else {
            # Read successfully with no review: the CIS tests fail on a stored empty set and skip when nothing is stored.
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'AccessReviewDefinitions' -Data @() -AddCount -ClearOnEmpty
        }

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $($Definitions.Count) access review definitions" -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache access review definitions: $($_.Exception.Message)" -sev Error
        throw
    }
}
