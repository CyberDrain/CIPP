function Get-CIPPBaselineAtpPolicyForO365State {
    <#
    .SYNOPSIS
        Prepare hook for AtpPolicyForO365: Safe Documents is only graded on a tenant licensed for it.
    .DESCRIPTION
        The standard runs on any tenant with SharePoint and Defender for Office 365, but Safe Documents
        needs the SAFEDOCS service plan, which Defender for Office 365 does not include.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Capabilities = $(try { Get-CIPPTenantCapabilities -TenantFilter $TenantFilter } catch { $null })

    @{
        Current  = @((New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ExoAtpPolicyForO365').Where({ $_ }))[0]
        Expected = if ($Capabilities.SAFEDOCS -ne $true) { [PSCustomObject]@{ EnableATPForSPOTeamsODB = $true } }
    }
}
