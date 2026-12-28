function Edit-CIPPBaselineDefenderPolicy {
    <#
    .SYNOPSIS
        Rewrites an existing Defender baseline policy in place, so its id and assignments survive.
    .DESCRIPTION
        Assignments are replaced only when the baseline names a target and the policy does not
        match it.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string]$TenantFilter,
        $Current,
        $Body,
        [string]$AssignTo
    )

    # A PUT for assignment drift alone would discard settings the baseline does not grade.
    if (-not $Current.assignmentOnly) {
        $Json = ConvertTo-Json -Depth 15 -Compress -InputObject $Body
        $null = New-GraphPostRequest -uri "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies('$($Current.policyId)')" -tenantid $TenantFilter -type PUT -body $Json
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Updated the '$($Body.name)' policy in place." -Sev 'Info'
    }
    if ($Current.isAssigned -eq $false) {
        $Groups = $Current.assignmentGroups ?? @{ GroupName = $AssignTo }
        $null = Set-CIPPAssignedPolicy @Groups -PolicyId $Current.policyId -Type 'configurationPolicies' -AssignmentMode 'replace' -TenantFilter $TenantFilter -APIName 'Baselines'
    }
}
