function Invoke-CIPPBaselineDefenderEDRPolicy {
    <#
    .SYNOPSIS
        DefenderEDRPolicy executor: creates or updates the 'EDR Configuration' settings catalog policy.
    .DESCRIPTION
        A missing policy is created through the Set-CIPPDefenderEDRPolicy helper, which owns the
        settings tree and the assignment. An existing one is rewritten in place with the same
        body, so its id and assignments survive.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $EDRSettings = @{
        Config        = [bool]$Remediate.config
        SampleSharing = [bool]$Remediate.sampleSharing
        AssignTo      = [string]($Remediate.assignTo.value ?? $Remediate.assignTo ?? 'none')
    }

    if ($EDRSettings.AssignTo -ne 'none' -and ($EDRSettings.AssignTo -eq 'customGroup' -or "$($Remediate.excludeGroup)".Trim()) -and -not $Current.assignmentGroups) {
        throw 'The Intune policies could not be read on this run, so the groups were not checked. Nothing was changed.'
    }

    if ([string]::IsNullOrWhiteSpace("$($Current.policyId)")) {
        $Result = Set-CIPPDefenderEDRPolicy -TenantFilter $TenantFilter -EDR $EDRSettings -Groups $Current.assignmentGroups -APIName 'Baselines'
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "$Result" -Sev 'Info'
    } else {
        if (-not ($EDRSettings.Config -or $EDRSettings.SampleSharing)) { throw 'Both EDR settings are switched off, so there is nothing to write to the policy. Switch at least one on.' }
        $Body = Set-CIPPDefenderEDRPolicy -EDR $EDRSettings -TemplateOnly
        Edit-CIPPBaselineDefenderPolicy -TenantFilter $TenantFilter -Current $Current -Body $Body -AssignTo $EDRSettings.AssignTo
    }
}
