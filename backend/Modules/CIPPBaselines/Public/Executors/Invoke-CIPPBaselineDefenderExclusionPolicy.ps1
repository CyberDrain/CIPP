function Invoke-CIPPBaselineDefenderExclusionPolicy {
    <#
    .SYNOPSIS
        DefenderExclusionPolicy executor: creates or updates the 'Default AV Exclusion Policy'
        settings catalog policy.
    .DESCRIPTION
        A missing policy is created through the Set-CIPPDefenderExclusionPolicy helper with only
        the configured collections. An existing one is rewritten in place with the same body,
        so its id and assignments survive.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Extensions = @(("$($Remediate.excludedExtensions)" -replace ' ', '') -split ',' | Where-Object { $_ } | Sort-Object)
    $Paths = @("$($Remediate.excludedPaths)" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object)
    $Processes = @("$($Remediate.excludedProcesses)" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object)

    $ExclusionSettings = @{
        AssignTo = [string]($Remediate.assignTo.value ?? $Remediate.assignTo ?? 'none')
    }
    if ($Extensions.Count -gt 0) { $ExclusionSettings['excludedExtensions'] = $Extensions }
    if ($Paths.Count -gt 0) { $ExclusionSettings['excludedPaths'] = $Paths }
    if ($Processes.Count -gt 0) { $ExclusionSettings['excludedProcesses'] = $Processes }

    if ($ExclusionSettings.AssignTo -ne 'none' -and ($ExclusionSettings.AssignTo -eq 'customGroup' -or "$($Remediate.excludeGroup)".Trim()) -and -not $Current.assignmentGroups) {
        throw 'The Intune policies could not be read on this run, so the groups were not checked. Nothing was changed.'
    }

    if ([string]::IsNullOrWhiteSpace("$($Current.policyId)")) {
        $Result = Set-CIPPDefenderExclusionPolicy -TenantFilter $TenantFilter -DefenderExclusions $ExclusionSettings -Groups $Current.assignmentGroups -APIName 'Baselines'
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "$Result" -Sev 'Info'
    } else {
        $Body = Set-CIPPDefenderExclusionPolicy -DefenderExclusions $ExclusionSettings -TemplateOnly
        Edit-CIPPBaselineDefenderPolicy -TenantFilter $TenantFilter -Current $Current -Body $Body -AssignTo $ExclusionSettings.AssignTo
    }
}
