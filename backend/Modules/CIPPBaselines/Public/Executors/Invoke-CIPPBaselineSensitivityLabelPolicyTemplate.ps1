function Invoke-CIPPBaselineSensitivityLabelPolicyTemplate {
    <#
    .SYNOPSIS
        SensitivityLabelPolicyTemplate executor: sends the one additive write the prepare hook worked out from the cache.
    .DESCRIPTION
        Never reads. A policy already in line reports no change. A policy the template cannot fix (labels not created yet, the
        policy being deleted, a restricted audience, a missing policy and a template without an audience) throws with the
        reason, so the row reads Error and nothing is written. Otherwise Set-CIPPSensitivityLabelPolicy sends the carried write
        and logs it; its throw makes the row Error. The next cache refresh verifies the change.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    if ($null -eq $Current) { throw 'Nothing was written: CIPP has not read the labels and label policies of this tenant yet.' }
    $Policies = @(@($Current.nonCompliantLabelPolicies).Where({ $_ }))
    if ($Policies.Count -eq 0) { return [PSCustomObject]@{ Changed = $false } }
    if (-not $Current.remediation) {
        throw "Deploying the label policy template cannot fix this policy. $(@(foreach ($Policy in $Policies) { "$($Policy.Reason)" }) -join ' ')"
    }
    $null = Set-CIPPSensitivityLabelPolicy -TenantFilter $TenantFilter -Comparison $Current.remediation -APIName 'Baselines'
}
