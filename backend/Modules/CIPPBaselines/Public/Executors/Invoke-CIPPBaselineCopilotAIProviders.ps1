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

    $Params = @{ TenantFilter = $TenantFilter; APIName = 'Baselines'; Access = @{}; Groups = $Current.groups ?? @{} }
    foreach ($Key in $Changes.PSBase.Keys) {
        if ($Key -eq 'anthropicHosting') { $Params.AnthropicHosting = $Changes[$Key] } else { $Params.Access[$Key] = $Changes[$Key] }
    }
    $null = Set-CIPPCopilotAIProvider @Params
}
