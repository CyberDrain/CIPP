function Get-CIPPBaselineGroupExpirationPolicyState {
    <#
    .SYNOPSIS
        Prepare hook for GroupExpirationPolicy: grades the tenant's single group lifecycle policy.
    .DESCRIPTION
        A hook because what is graded depends on the chosen mode, and a tenant without a policy is a
        legitimate answer: no policy means no group expires, so it reads as managedGroupTypes None.
        All and Selected grade type, lifetime and the ownerless-groups email (a semicolon list compared
        as a lowercase sorted set, so reordering is not drift); None grades the type only.
        With Selected and group names given, the policy's groups grade as the exact set of Microsoft 365
        groups whose display names match (comma-separated, wildcards allowed), and the groups to add and
        remove ride on Current for the executor. Names that match no group leave the groups ungraded,
        so a typo never empties the policy.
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
    $DesiredEmails = (@(("$($V.alternateNotificationEmails)" -split ';').Trim().ToLowerInvariant()) -ne '' | Sort-Object -Unique) -join ';'

    # Graph rejects a policy without a notification email.
    if ($Mode -notin @('All', 'Selected', 'None') -or ($Mode -ne 'None' -and -not $DesiredEmails)) { return @{ Current = $null; ConfigError = $true } }

    # The engine collects once and re-runs the hook; a reason keeps a still-missing cache from remediating blind.
    if (-not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'GroupLifecyclePolicy')) { return @{ Current = $null; NoDataReason = 'the group expiration policy could not be read for this tenant' } }
    $Policy = @(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'GroupLifecyclePolicy').Where({ $_ }))[0]

    $Current = [PSCustomObject]@{
        managedGroupTypes           = if ($Policy) { "$($Policy.managedGroupTypes)" } else { 'None' }
        groupLifetimeInDays         = if ($Policy) { [int]$Policy.groupLifetimeInDays } else { $null }
        alternateNotificationEmails = if ($Policy) { (@(("$($Policy.alternateNotificationEmails)" -split ';').Trim().ToLowerInvariant()) -ne '' | Sort-Object -Unique) -join ';' } else { $null }
        policyId                    = $Policy.id
    }

    if ($Mode -eq 'None') { return @{ Expected = [PSCustomObject]@{ managedGroupTypes = 'None' }; Current = $Current } }

    $Expected = [PSCustomObject]@{
        managedGroupTypes           = $Mode
        groupLifetimeInDays         = [int]$V.groupLifetimeInDays
        alternateNotificationEmails = $DesiredEmails
    }

    $Names = @(if ($Mode -eq 'Selected') { "$($V.selectedGroups)".Split(',').Trim().Where({ $_ }) })
    if ($Names.Count -gt 0) {
        $NameById = @{}
        $Wanted = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($Group in @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'Groups')) {
            if ('Unified' -notin @($Group.groupTypes)) { continue }
            $NameById[$Group.id] = $Group.displayName
            foreach ($Name in $Names) {
                if ($Group.displayName -like ($Name -replace '\[', '`[' -replace '\]', '`]')) { $null = $Wanted.Add($Group.id); break }
            }
        }
        if ($Wanted.Count -gt 0) {
            $InPolicy = [System.Collections.Generic.HashSet[string]]::new([string[]]@(@($Policy.groupIds).Where({ $_ })))
            $Expected.PSObject.Properties.Add([psnoteproperty]::new('groups', ((@($Wanted).ForEach({ $NameById[$_] }) | Sort-Object) -join ', ')))
            $Current.PSObject.Properties.Add([psnoteproperty]::new('groups', ((@($InPolicy).ForEach({ $NameById[$_] ?? $_ }) | Sort-Object) -join ', ')))
            $Current.PSObject.Properties.Add([psnoteproperty]::new('addGroupIds', @(@($Wanted).Where({ -not $InPolicy.Contains($_) }))))
            $Current.PSObject.Properties.Add([psnoteproperty]::new('removeGroupIds', @(@($InPolicy).Where({ -not $Wanted.Contains($_) }))))
        }
    }

    @{ Expected = $Expected; Current = $Current }
}
