function Invoke-CIPPBaselineCopilotAIProviders {
    <#
    .SYNOPSIS
        CopilotAIProviders executor: writes only the settings the prepare hook found different.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Changes = $Current.changes
    if (-not $Changes -or $Changes.PSBase.Count -eq 0) { return }
    $null = Set-CIPPCopilotAIProvider -TenantFilter $TenantFilter -APIName 'Baselines' @Changes
}
