function Get-CIPPMFASignInMethodStatus {
    <#
    .SYNOPSIS
        Whether a manual MFA report sync would look up the tenant's MFA methods now, with the reason as user-facing text
    .DESCRIPTION
        Shared by the sync response (ExecCIPPDBCache) and the lookup itself (Set-CIPPDBCacheMFASignInMethods), so both
        give the same reason. The lookup reads every user one at a time, so it runs only without Entra ID P1, not while
        one is running, and at most once every 7 days.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$TenantFilter)

    if (Test-CIPPStandardLicense -StandardName 'MFAReport' -TenantFilter $TenantFilter -Preset Entra -SkipLog) {
        return [PSCustomObject]@{ Due = $false; Message = 'MFA methods come from the Entra ID P1 registration report.' }
    }

    $Bridge = 'Craft.Services.OrchestratorBridge' -as [type]
    if ($Bridge -and $Bridge.GetMethod('IsRunActive') -and $Bridge::IsRunActive("MFASignInMethods_$TenantFilter")) {
        return [PSCustomObject]@{ Due = $false; Message = 'An MFA methods lookup is already running for this tenant.' }
    }

    $LastLookup = Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFASignInMethods' -CountsOnly
    if ($LastLookup.Timestamp -and [DateTimeOffset]$LastLookup.Timestamp -gt [DateTimeOffset]::UtcNow.AddDays(-7)) {
        $Last = [DateTimeOffset]$LastLookup.Timestamp
        return [PSCustomObject]@{
            Due     = $false
            Message = "MFA methods were looked up on $($Last.ToString('yyyy-MM-dd HH:mm')) UTC and can be looked up again after $($Last.AddDays(7).ToString('yyyy-MM-dd HH:mm')) UTC."
        }
    }

    # Two calls per user at about 0.75 users a second under Graph throttling; the MFA report's user count sizes it
    $Users = [int](Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFAState' -CountsOnly).DataCount
    $Minutes = [Math]::Max(1, [Math]::Ceiling($Users / 0.75 / 60))
    $Estimate = if ($Users -gt 0) { " (about $Users $(if ($Users -eq 1) { 'user' } else { 'users' }), roughly $Minutes $(if ($Minutes -eq 1) { 'minute' } else { 'minutes' }))" }
    [PSCustomObject]@{
        Due     = $true
        Message = "The tenant has no Entra ID P1, so each user's MFA methods are also looked up$Estimate."
    }
}
