function Get-CIPPBaselineAuditLogRetentionPolicyState {
    <#
    .SYNOPSIS
        Prepare hook for AuditLogRetentionPolicy: the named audit log retention policy's
        duration and priority.
    .DESCRIPTION
        A tenant without a policy of that name grades as drift with empty values, so the
        executor creates it; a declarative read would report No Data and never create it.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $V = $Item.Variables
    $Name = "$($V.PolicyName.value ?? $V.PolicyName)".Trim()
    $Duration = "$($V.RetentionDuration.value ?? $V.RetentionDuration)"
    $Priority = "$($V.Priority.value ?? $V.Priority)" -as [int]
    if (-not $Name -or -not $Duration -or $Priority -lt 1 -or $Priority -gt 10000) {
        return @{ Current = $null; NoDataReason = 'the policy needs a name, a retention duration and a priority from 1 to 10000'; ConfigError = $true }
    }

    $Policies = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'ComplianceAuditLogRetentionPolicies')
    if ($Policies.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'ComplianceAuditLogRetentionPolicies')) {
        return @{ Current = $null }
    }

    $Policy = $null
    foreach ($Candidate in $Policies) {
        if ("$($Candidate.Name)" -eq $Name) { $Policy = $Candidate; break }
    }

    @{
        Expected = [PSCustomObject]@{ RetentionDuration = $Duration; Priority = $Priority }
        Current  = [PSCustomObject]@{
            RetentionDuration = "$($Policy.RetentionDuration)"
            Priority          = $(if ($Policy) { [int]$Policy.Priority } else { $null })
        }
    }
}
