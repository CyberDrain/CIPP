function Invoke-CIPPBaselineAutoSensitivityLabelPolicyTemplate {
    <#
    .SYNOPSIS
        AutoSensitivityLabelPolicyTemplate executor: sends the ordered writes the prepare hook worked out from the cache.
    .DESCRIPTION
        Never reads. A policy already in line reports no change. A policy the template cannot fix (the label not created yet, a rule name taken
        by another policy, a policy being deleted or limited, a policy that is not on and should be, a variable without a value) throws
        with the reason, so the row reads Error and nothing is written. Otherwise Set-CIPPAutoSensitivityLabelPolicy sends the carried writes
        and logs each one; its failure is thrown so the row reads Error, and the next run adds what is still missing.
        A policy held for another reason is still set back to simulation when the mode option says so, then the reason is thrown. A policy that should be
        on and is not gets its other repairs, then the step left for a technician is thrown.
        The next cache collection verifies the change. A write creates the policy in simulation, adds a location or a rule, replaces the whole condition
        of a rule the template names, sets the label and the overwrite setting or a rule's on or off state, or sets a policy back to simulation. It never
        removes a rule or a location and never turns a policy on.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    if ($null -eq $Current) { throw 'Nothing was written: CIPP has not read the labels and auto-labeling policies of this tenant yet.' }
    $Policies = @(@($Current.nonCompliantAutoLabelPolicies).Where({ $_ }))
    if ($Policies.Count -eq 0) { return [PSCustomObject]@{ Changed = $false } }
    if (-not $Current.remediation) {
        throw "Deploying the auto-labeling policy template cannot fix this policy. $(@(foreach ($Policy in $Policies) { "$($Policy.Reason)" }) -join ' ')"
    }
    $Outcome = Set-CIPPAutoSensitivityLabelPolicy -TenantFilter $TenantFilter -Comparison $Current.remediation -APIName 'Baselines'
    if ($Outcome.Failure) { throw $Outcome.Failure }
    $Held = @($Policies.Where({ $_.Reason }))
    if ($Held.Count) {
        throw "The auto-labeling policy was set back to simulation, and the template cannot fix anything else in it. $(@(foreach ($Policy in $Held) { "$($Policy.Reason)" }) -join ' ')"
    }
    if ('Mode' -in @($Current.remediation.Differences) -and -not @($Current.remediation.Writes).Where({ $_.Cmdlet -eq 'Set-AutoSensitivityLabelPolicy' -and $_.Params.Mode }).Count) {
        throw "$($Current.remediation.Message)"
    }
}
