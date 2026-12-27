function Invoke-CIPPBaselineAtpPolicyForO365 {
    <#
    .SYNOPSIS
        AtpPolicyForO365 executor: the definition's ExoRequest write, without Safe Documents on a tenant not licensed for it.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Capabilities = $(try { Get-CIPPTenantCapabilities -TenantFilter $TenantFilter } catch { $null })
    if ($Capabilities.SAFEDOCS -ne $true) {
        foreach ($Step in $Remediate.cmdlets) {
            $Step.params.PSObject.Properties.Remove('EnableSafeDocs')
            $Step.params.PSObject.Properties.Remove('AllowSafeDocsOpen')
        }
    }

    Invoke-CIPPBaselineExoRequest -Remediate $Remediate -TenantFilter $TenantFilter -Current $Current
}
