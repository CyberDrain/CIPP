function Get-CIPPBaselineCopilotAIProvidersState {
    <#
    .SYNOPSIS
        Prepare hook for CopilotAIProviders.
    .DESCRIPTION
        Grades only the configured settings. The EU-only hosting setting grades as notApplicable on both
        sides for tenants outside the EU, so a mixed baseline does not drift there.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Expected = [ordered]@{}
    foreach ($Key in 'anthropicAccess', 'anthropicHosting', 'openAIAccess') {
        $Value = "$($Item.Variables.$Key.value ?? $Item.Variables.$Key)"
        if ($Value) { $Expected[$Key] = $Value }
    }
    if ($Expected.Count -eq 0) { return @{ Current = $null; NoDataReason = 'no settings are configured'; ConfigError = $true } }

    $State = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'CopilotAIProviders')[0]
    if (-not $State) { return @{ Current = $null } }

    $Current = [ordered]@{}
    $Changes = @{}
    foreach ($Key in @($Expected.Keys)) {
        $Current[$Key] = "$($State.$Key)"
        if ($Current[$Key] -eq 'notApplicable') { $Expected[$Key] = 'notApplicable' }
        elseif ($Current[$Key] -ne $Expected[$Key]) { $Changes[$Key] = $Expected[$Key] }
    }
    # Carried for the executor; only Expected's keys are graded.
    $Current.changes = $Changes

    @{ Expected = [PSCustomObject]$Expected; Current = [PSCustomObject]$Current }
}
