function Get-CIPPBaselineSPBlockCopilotSiteIndexingState {
    <#
    .SYNOPSIS
        Prepare hook for SPBlockCopilotSiteIndexing: sites in scope that Copilot can still index.
    .DESCRIPTION
        Reads the SharePointSiteListing cache (written by the SharePointSiteUsage collector). Every
        active site is in scope, or only sites whose display name matches a configured pattern.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $BlockAll = "$($Item.Variables.BlockAllSites ?? $true)" -eq 'True'
    $Patterns = @(foreach ($Pattern in "$($Item.Variables.SiteNamePattern)" -split ',') { if ($Pattern.Trim()) { $Pattern.Trim() } })
    if (-not $BlockAll -and $Patterns.Count -eq 0) {
        return @{ Current = $null; ConfigError = $true; NoDataReason = 'choose all sites or enter a site name pattern in the baseline' }
    }

    $Sites = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'SharePointSiteListing' -CollectorType 'SharePointSiteUsage' -Fields 'displayName', 'webUrl', 'archiveStatus', 'isPersonalSite', 'restrictedFromOrgSearch')
    if ($Sites.Count -eq 0) { return @{ Current = $null; NoDataReason = 'the SharePoint site cache has no data for this tenant' } }

    $Targets = [System.Collections.Generic.List[object]]::new()
    foreach ($Site in $Sites) {
        if (-not $Site.webUrl -or $Site.archiveStatus -ne 'active' -or $Site.isPersonalSite -eq $true -or $Site.restrictedFromOrgSearch -eq $true) { continue }
        if ($Site.webUrl -match '^https://[^/]+-(admin|my)\.sharepoint\.') { continue }
        if (-not $BlockAll) {
            $Matched = $false
            foreach ($Pattern in $Patterns) { if ("$($Site.displayName)" -like $Pattern) { $Matched = $true; break } }
            if (-not $Matched) { continue }
        }
        $Targets.Add([PSCustomObject]@{ siteUrl = "$($Site.webUrl)"; displayName = "$($Site.displayName)" })
    }

    @{
        Current = [PSCustomObject]@{
            offenders = @($Targets.siteUrl | Sort-Object)
            targets   = @($Targets)
        }
    }
}
