function Invoke-CIPPBaselineCopilotFlexRouting {
    <#
    .SYNOPSIS
        CopilotFlexRouting executor: allows or blocks Copilot flex routing outside the EU.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $null = Set-CIPPCopilotAIProvider -TenantFilter $TenantFilter -APIName 'Baselines' -FlexRouting $Remediate.flexRouting
}
