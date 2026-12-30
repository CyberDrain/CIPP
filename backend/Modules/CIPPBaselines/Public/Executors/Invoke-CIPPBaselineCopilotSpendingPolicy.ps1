function Invoke-CIPPBaselineCopilotSpendingPolicy {
    <#
    .SYNOPSIS
        CopilotSpendingPolicy executor: creates or updates the all-users or group Copilot spending policy.
    .DESCRIPTION
        Re-reads the policy live for its current ETag. The name is only set when creating.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Wanted = $Current.desired
    $Policy = if ($Current.policyId) { @(Get-CIPPCopilotSpendingPolicy -TenantFilter $TenantFilter).Where({ $_.id -eq $Current.policyId }, 'First')[0] }

    $Desired = @{
        periodLimit     = $Wanted.periodLimit
        perUserLimit    = $Wanted.perUserLimit
        enabledServices = @($Wanted.enabledServices)
    }
    if (-not $Policy) {
        $Desired.displayName = $Wanted.policyName
        $Desired.scope = $Wanted.scope ?? 'allUsers'
    }
    if ($Desired.scope -eq 'selectedGroups' -or $Policy.scope -eq 'selectedGroups') { $Desired.assignedGroups = @($Wanted.assignedGroups) }
    if ($Wanted.alertThresholds) {
        $Desired.alertThresholds = $Wanted.alertThresholds
        $Desired.alertsEnabled = $true
    }
    if (@($Wanted.recipients).Count) { $Desired.recipients = @($Wanted.recipients) }

    $Changes = @(Set-CIPPCopilotSpendingPolicy -TenantFilter $TenantFilter -Current $Policy -Desired $Desired)
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Copilot spending policy: $(if ($Changes.Count) { $Changes -join '; ' } else { 'no changes needed' })" -Sev 'Info'
}
