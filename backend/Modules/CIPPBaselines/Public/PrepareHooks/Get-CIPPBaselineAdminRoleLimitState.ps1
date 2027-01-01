function Get-CIPPBaselineAdminRoleLimitState {
    <#
    .SYNOPSIS
        Prepare hook for AdminRoleLimit: lists who holds an admin role once there are more than the maximum.
    .DESCRIPTION
        At or below the maximum nothing is graded, so the standard is compliant. Above it every account
        is its own label-keyed diff, like the detect drift standards, so known accounts are accepted one
        by one and an account added later is new drift. Report-only by design: no remediate executor.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Item, $TenantFilter)

    $RoleId = "$($Item.Variables.role.value ?? $Item.Variables.role)"
    $RoleName = "$($Item.Variables.role.label ?? $RoleId)"
    $Roles = @(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'Roles' -Fields 'roleTemplateId', 'members').Where({ $_ }))
    if ($Roles.Count -eq 0) { return @{ Current = $null } }

    # A role nobody was ever assigned is missing from the cache, an empty one has an empty list.
    # Null means the member read failed and must not count as nobody.
    $Role = $Roles.Where({ $_.roleTemplateId -eq $RoleId }, 'First')[0]
    if ($Role -and $null -eq $Role.members) { return @{ Current = $null; NoDataReason = "the members of the $RoleName role could not be read" } }

    # Without a PIM licence there is no eligibility to read. With one, an uncollected cache must not count as nobody.
    $HasPIM = Test-CIPPStandardLicense -StandardName 'AdminRoleLimit' -TenantFilter $TenantFilter -Preset PIM -SkipLog
    if ($HasPIM) {
        $null = Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'RoleEligibilitySchedules' -Fields 'id'
        if (-not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'RoleEligibilitySchedules')) {
            return @{ Current = $null; NoDataReason = 'the PIM eligible role assignments could not be collected' }
        }
    }

    $GroupMembers = $null
    $EligibleUsers = [System.Collections.Generic.List[object]]::new()
    $Accounts = [ordered]@{}
    # Active before eligible: the first entry of an account is the one shown.
    foreach ($Holder in @(Get-CippDbRoleMembers -TenantFilter $TenantFilter -RoleTemplateId $RoleId | Sort-Object -Stable { $_.AssignmentType -eq 'Eligible' })) {
        $Status = if ($Holder.AssignmentType -eq 'Eligible') { 'PIM eligible' } else { 'active' }
        $Principals = @($Holder)
        if ($Holder.'@odata.type' -eq '#microsoft.graph.group') {
            if ($null -eq $GroupMembers) {
                $GroupMembers = @{}
                foreach ($Group in (Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'Groups' -Fields 'id', 'members')) { $GroupMembers["$($Group.id)"] = $Group.members }
                # What is cached counts even when the licence is not known; only a licensed tenant collects it.
                $GroupEligibility = @(if ($HasPIM -or (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'PIMGroupEligibilitySchedules')) {
                        Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'PIMGroupEligibilitySchedules' -Fields 'groupId', 'accessId', 'status', 'eligibleUsers'
                    }).Where({ $_.accessId -eq 'member' -and (-not $_.status -or $_.status -in 'Provisioned', 'PendingProvisioning', 'ScheduleCreated') })
                if ($HasPIM -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'PIMGroupEligibilitySchedules')) {
                    return @{ Current = $null; NoDataReason = "the PIM eligible members of the groups holding the $RoleName role could not be collected" }
                }
            }
            # Unknown members: the group itself stays in as one account.
            if ($null -ne $GroupMembers["$($Holder.id)"]) {
                $Principals = @($GroupMembers["$($Holder.id)"])
                $Status = "$Status through the group $($Holder.displayName)"
            }
            foreach ($User in $GroupEligibility.Where({ $_.groupId -eq $Holder.id }).eligibleUsers) { $EligibleUsers.Add(@{ User = $User; Group = $Holder.displayName }) }
        }
        foreach ($Principal in $Principals) {
            # A principal without a type lives in another tenant (GDAP) or is deleted.
            $Kind = switch ($Principal.'@odata.type') {
                '#microsoft.graph.user' { 'User' }
                '#microsoft.graph.servicePrincipal' { if ($Item.Variables.countApps -ne $false) { 'App' } }
                '#microsoft.graph.group' { 'Group' }
            }
            if (-not $Kind -or $Accounts.Contains("$($Principal.id)")) { continue }
            $Accounts["$($Principal.id)"] = @{
                Name   = "$($Principal.displayName) ($($Principal.userPrincipalName ?? $Principal.appId ?? $Principal.id))"
                Status = "$Kind, $Status"
            }
        }
    }
    foreach ($Eligible in $EligibleUsers) {
        if (-not $Eligible.User.id -or $Accounts.Contains("$($Eligible.User.id)")) { continue }
        $Accounts["$($Eligible.User.id)"] = @{
            Name   = "$($Eligible.User.displayName) ($($Eligible.User.userPrincipalName))"
            Status = "User, PIM eligible through the group $($Eligible.Group)"
        }
    }

    $Expected = [PSCustomObject]@{}
    $Current = [PSCustomObject]@{}
    if ($Accounts.Count -gt [int]$Item.Variables.maximumAccounts) {
        foreach ($Account in $Accounts.Values) {
            $Expected.PSObject.Properties.Add([psnoteproperty]::new($Account.Name, $null))
            $Current.PSObject.Properties.Add([psnoteproperty]::new($Account.Name, $Account.Status))
        }
    }
    @{ Expected = $Expected; Current = $Current }
}
