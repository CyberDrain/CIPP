function Get-CIPPBaselineGroupExpirationPolicyState {
    <#
    .SYNOPSIS
        Prepare hook for GroupExpirationPolicy: grades the tenant's single group lifecycle policy.
    .DESCRIPTION
        A hook because what is graded depends on the chosen mode, and a tenant without a policy is a
        legitimate answer: no policy means no group expires, so it reads as managedGroupTypes None.
        All grades type, lifetime and the ownerless-groups email (a semicolon list compared as a
        lowercase sorted set, so reordering is not drift); None grades the type only. The policy id
        rides on Current for the executor.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $V = $Item.Variables
    $Mode = "$($V.managedGroupTypes.value ?? $V.managedGroupTypes)"
    $NormalizeEmails = { param($Value) (@(("$Value" -split ';').Trim().ToLowerInvariant()) -ne '' | Sort-Object -Unique) -join ';' }
    $DesiredEmails = & $NormalizeEmails $V.alternateNotificationEmails

    # Only All and None are offered; Graph rejects a policy without a notification email.
    if ($Mode -notin @('All', 'None') -or ($Mode -eq 'All' -and -not $DesiredEmails)) { return @{ Current = $null; ConfigError = $true } }

    # The engine collects once and re-runs the hook; a reason keeps a still-missing cache from remediating blind.
    if (-not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'GroupLifecyclePolicy')) { return @{ Current = $null; NoDataReason = 'the group expiration policy could not be read for this tenant' } }
    $Policy = @(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'GroupLifecyclePolicy').Where({ $_ }))[0]

    $Current = [PSCustomObject]@{
        managedGroupTypes           = if ($Policy) { "$($Policy.managedGroupTypes)" } else { 'None' }
        groupLifetimeInDays         = if ($Policy) { [int]$Policy.groupLifetimeInDays } else { $null }
        alternateNotificationEmails = if ($Policy) { & $NormalizeEmails $Policy.alternateNotificationEmails } else { $null }
        policyId                    = $Policy.id
    }

    $Expected = if ($Mode -eq 'All') {
        [PSCustomObject]@{
            managedGroupTypes           = 'All'
            groupLifetimeInDays         = [int]$V.groupLifetimeInDays
            alternateNotificationEmails = $DesiredEmails
        }
    } else {
        [PSCustomObject]@{ managedGroupTypes = 'None' }
    }

    @{ Expected = $Expected; Current = $Current }
}
