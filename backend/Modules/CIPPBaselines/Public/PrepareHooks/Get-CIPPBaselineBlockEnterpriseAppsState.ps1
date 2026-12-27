function Get-CIPPBaselineBlockEnterpriseAppsState {
    <#
    .SYNOPSIS
        Prepare hook for BlockEnterpriseApps: listed app IDs whose service principal is missing
        or still enabled.
    .DESCRIPTION
        Reads the ServicePrincipals cache. A listed app with no service principal is an offender
        too: the remediation creates it disabled, so users cannot consent to it later. Entries
        that are not GUIDs, and CIPP's own app ID, stop the run as a settings error instead of
        being skipped silently.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $CippAppId = [Environment]::GetEnvironmentVariable('ApplicationID')
    $AppIds = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Entry in @($Item.Variables.apps)) {
        $Value = "$($Entry.value ?? $Entry)".Trim()
        if (-not $Value) { continue }
        $Parsed = [guid]::Empty
        if (-not [guid]::TryParse($Value, [ref]$Parsed)) {
            return @{ Current = $null; NoDataReason = "'$Value' is not an app ID - enter the application (client) ID"; ConfigError = $true }
        }
        if ($CippAppId -and $Parsed.ToString() -eq $CippAppId) {
            return @{ Current = $null; NoDataReason = "CIPP's own app ($CippAppId) cannot be blocked - remove it from the list"; ConfigError = $true }
        }
        [void]$AppIds.Add($Parsed.ToString())
    }
    if ($AppIds.Count -eq 0) { return @{ Current = $null; NoDataReason = 'no app IDs are listed'; ConfigError = $true } }

    $ServicePrincipals = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'ServicePrincipals' -Fields 'accountEnabled', 'appId', 'displayName')
    if ($ServicePrincipals.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'ServicePrincipals')) {
        return @{ Current = $null }
    }
    $ByAppId = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Sp in $ServicePrincipals) { if ($Sp.appId) { $ByAppId["$($Sp.appId)"] = $Sp } }

    $Offenders = [System.Collections.Generic.List[string]]::new()
    $Targets = [System.Collections.Generic.List[object]]::new()
    foreach ($AppId in $AppIds) {
        $Sp = $null
        if ($ByAppId.TryGetValue($AppId, [ref]$Sp)) {
            if ($Sp.accountEnabled -eq $false) { continue }
            $Offenders.Add("$($Sp.displayName) ($AppId)")
        } else {
            $Offenders.Add("$AppId (not in the tenant yet)")
        }
        $Targets.Add([PSCustomObject]@{ appId = $AppId })
    }

    @{
        Current = [PSCustomObject]@{
            offenders = @($Offenders)
            targets   = @($Targets)
        }
    }
}
