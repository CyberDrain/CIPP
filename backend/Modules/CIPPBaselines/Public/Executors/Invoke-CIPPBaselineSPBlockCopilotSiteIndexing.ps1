function Invoke-CIPPBaselineSPBlockCopilotSiteIndexing {
    <#
    .SYNOPSIS
        SPBlockCopilotSiteIndexing executor: turns on RestrictContentOrgWideSearch on each offending site.
    .DESCRIPTION
        One concurrent Set-CIPPSPOSiteBulk batch over the hook's targets, app-only with the SAM
        certificate. Continues past per-site failures and throws only when every write failed.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    if ($null -eq $Current) { throw 'SPBlockCopilotSiteIndexing: no SharePoint site data to remediate from.' }
    $Targets = @(@($Current.targets).Where({ $_.siteUrl }))
    if ($Targets.Count -eq 0) { return }

    $BulkSites = @(foreach ($Target in $Targets) { @{ SiteUrl = $Target.siteUrl; Properties = @{ RestrictContentOrgWideSearch = $true } } })
    $Results = @(Set-CIPPSPOSiteBulk -TenantFilter $TenantFilter -Sites $BulkSites -UseCertificate)
    $Succeeded = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $FirstError = $null
    foreach ($Result in $Results) {
        if ($Result.Success) { [void]$Succeeded.Add("$($Result.SiteUrl)") } elseif (-not $FirstError) { $FirstError = "$($Result.SiteUrl): $($Result.Error)" }
    }

    $Failed = $Targets.Count - $Succeeded.Count
    if ($Succeeded.Count -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Blocked Copilot from indexing $($Succeeded.Count) of $($Targets.Count) SharePoint site(s)." -Sev 'Info'
    }
    if ($Failed -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Could not block Copilot from indexing $Failed SharePoint site(s). First failure: $FirstError" -Sev 'Error'
    }
    if ($Succeeded.Count -eq 0) {
        throw "SPBlockCopilotSiteIndexing: all $Failed site writes failed. First failure: $FirstError"
    }
}
