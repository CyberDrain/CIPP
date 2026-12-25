function Get-CIPPBaselineBookingsState {
    <#
    .SYNOPSIS
        Prepare hook for Bookings: the tenant's Bookings state and, when the baseline says who may
        create booking pages, the OWA mailbox policies and mailbox assignments that decide it.
    .DESCRIPTION
        Page creation is graded only while Bookings is enabled and the baseline picks 'everyone' or
        'restricted'. Everyone expects BookingsMailboxCreationEnabled on every OWA mailbox policy.
        Restricted expects it off on every policy except CIPP-BookingsPageCreators, that policy on
        the mailboxes of the allowed groups' members (transitive) and on nobody else, and the
        policy's hardening settings equal to the default policy's. An unresolved group name or a
        failed membership lookup returns No Data rather than grading a partial scope.

        The writes are carried on Current (policyWrites, createAllowPolicy, mailboxWrites) so the
        executor changes exactly what the compare graded.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $AllowPolicyName = 'CIPP-BookingsPageCreators'
    # The settings CIPP's own OWA standards manage on the default policy. Add a property here when a new one does.
    $Mirrored = @('ItemsToOtherAccountsEnabled', 'AdditionalStorageProvidersAvailable', 'PersonalAccountsEnabled', 'PersonalAccountCalendarsEnabled', 'ConditionalAccessPolicy', 'FeedbackEnabled', 'NpsSurveysEnabled', 'SatisfactionEnabled', 'SetPhotoEnabled')

    $Org = $null
    foreach ($Row in @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ExoOrganizationConfig')) {
        if ($Row) { $Org = $Row; break }
    }
    $Enabled = $Item.Variables.enabled -eq $true
    $Mode = "$($Item.Variables.pageCreation)"
    $GradesPageCreation = $Enabled -and $Mode -in @('everyone', 'restricted')
    if ($null -eq $Org) {
        # Without a reason the engine still remediates, which would turn Bookings on before page creation is restricted.
        if ($GradesPageCreation) { return @{ Current = $null; NoDataReason = 'the Exchange organization config cache could not be collected for this tenant' } }
        return @{ Current = $null }
    }
    $Expected = [ordered]@{ BookingsEnabled = $Enabled }
    $Current = [ordered]@{ BookingsEnabled = $Org.BookingsEnabled }
    if (-not $GradesPageCreation) {
        return @{ Expected = [PSCustomObject]$Expected; Current = [PSCustomObject]$Current }
    }

    $Policies = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'OwaMailboxPolicy')
    if ($Policies.Count -eq 0) { return @{ Current = $null; NoDataReason = 'the OWA mailbox policies cache could not be collected for this tenant' } }

    $PolicyWrites = [System.Collections.Generic.List[object]]::new()
    $MailboxWrites = [System.Collections.Generic.List[object]]::new()
    $CreateAllowPolicy = $false

    if ($Mode -eq 'everyone') {
        $Blocking = [System.Collections.Generic.List[string]]::new()
        foreach ($Policy in $Policies) {
            if ($Policy.BookingsMailboxCreationEnabled -eq $true) { continue }
            $Blocking.Add("$($Policy.Name)")
            $PolicyWrites.Add(@{ Identity = "$($Policy.Identity)"; BookingsMailboxCreationEnabled = $true })
        }
        $Blocking.Sort([System.StringComparer]::OrdinalIgnoreCase)
        $Expected['PoliciesBlockingPageCreation'] = @()
        $Current['PoliciesBlockingPageCreation'] = $Blocking.ToArray()
    } else {
        $AllowPolicy = $null
        $DefaultPolicy = $null
        $Allowing = [System.Collections.Generic.List[string]]::new()
        foreach ($Policy in $Policies) {
            if ("$($Policy.Name)" -eq $AllowPolicyName) { $AllowPolicy = $Policy; continue }
            if ($Policy.IsDefault -eq $true -or ($null -eq $DefaultPolicy -and "$($Policy.Name)" -eq 'OwaMailboxPolicy-Default')) { $DefaultPolicy = $Policy }
            if ($Policy.BookingsMailboxCreationEnabled -eq $false) { continue }
            $Allowing.Add("$($Policy.Name)")
            $PolicyWrites.Add(@{ Identity = "$($Policy.Identity)"; BookingsMailboxCreationEnabled = $false })
        }
        if ($null -eq $DefaultPolicy) { return @{ Current = $null; NoDataReason = 'the tenant has no default OWA mailbox policy in the cache' } }
        if ($AllowPolicy.IsDefault -eq $true) { return @{ Current = $null; NoDataReason = "$AllowPolicyName is the tenant's default OWA mailbox policy, so every mailbox without its own policy could create booking pages - make another policy the default" } }
        $Allowing.Sort([System.StringComparer]::OrdinalIgnoreCase)
        $Expected['PoliciesAllowingPageCreation'] = @()
        $Current['PoliciesAllowingPageCreation'] = $Allowing.ToArray()

        $GroupNames = @(@(foreach ($Name in @($Item.Variables.allowedGroups)) { $Name = "$Name".Trim(); if ($Name) { $Name } }) | Select-Object -Unique)
        $MemberIds = @{}
        if ($GroupNames.Count -gt 0) {
            $GroupLookup = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind Group -Reference $GroupNames
            if ($GroupLookup.Reason) { return @{ Current = $null; NoDataReason = $GroupLookup.Reason; ConfigError = $GroupLookup.Failed.Count -eq 0 } }
            $GroupIds = @{}
            foreach ($Name in $GroupNames) {
                foreach ($Group in $GroupLookup.Matches[$Name]) { $GroupIds["$($Group.id)"] = $true }
            }
            $Requests = @(foreach ($GroupId in $GroupIds.Keys) {
                    @{ id = $GroupId; method = 'GET'; url = "groups/$GroupId/transitiveMembers/microsoft.graph.user?`$select=id&`$top=999" }
                })
            try {
                $Responses = @(New-GraphBulkRequest -tenantid $TenantFilter -Requests $Requests -asapp $true -Version 'v1.0')
            } catch {
                return @{ Current = $null; NoDataReason = "the group membership lookup failed: $($_.Exception.Message)" }
            }
            # A group with no answer or a missing page would read as members who left, and they would lose the policy.
            $Answered = 0
            foreach ($Response in $Responses) {
                if (-not $GroupIds.ContainsKey("$($Response.id)")) { continue }
                if ([int]$Response.status -lt 200 -or [int]$Response.status -gt 299) {
                    return @{ Current = $null; NoDataReason = "the group membership lookup returned $($Response.status) for group $($Response.id)" }
                }
                if ($Response.PagingIncomplete) {
                    return @{ Current = $null; NoDataReason = "the group membership lookup for group $($Response.id) is incomplete: $($Response.PagingError)" }
                }
                $Answered++
                foreach ($Member in @($Response.body.value)) { if ($Member.id) { $MemberIds["$($Member.id)"] = $true } }
            }
            if ($Answered -ne $GroupIds.Count) {
                return @{ Current = $null; NoDataReason = "the group membership lookup answered for $Answered of $($GroupIds.Count) groups" }
            }

            # The allow policy exists only while a group is named: with no groups nobody may create pages.
            $AllowExpected = [ordered]@{ BookingsMailboxCreationEnabled = $true }
            $AllowCurrent = [ordered]@{ BookingsMailboxCreationEnabled = $AllowPolicy.BookingsMailboxCreationEnabled }
            $AllowWrite = @{ Identity = $AllowPolicyName }
            if ($null -eq $AllowPolicy -or $AllowPolicy.BookingsMailboxCreationEnabled -ne $true) { $AllowWrite['BookingsMailboxCreationEnabled'] = $true }
            foreach ($Property in $Mirrored) {
                $Value = $DefaultPolicy.$Property
                if ($null -eq $Value) { continue }
                $AllowExpected[$Property] = $Value
                $AllowCurrent[$Property] = $AllowPolicy.$Property
                if ($null -eq $AllowPolicy -or "$($AllowPolicy.$Property)" -ne "$Value") { $AllowWrite[$Property] = $Value }
            }
            $Expected['AllowPolicy'] = [PSCustomObject]$AllowExpected
            $Current['AllowPolicy'] = if ($null -ne $AllowPolicy) { [PSCustomObject]$AllowCurrent }
            $CreateAllowPolicy = $null -eq $AllowPolicy
            if ($AllowWrite.Count -gt 1) { $PolicyWrites.Add($AllowWrite) }
        }

        $Missing = [System.Collections.Generic.List[string]]::new()
        $Extra = [System.Collections.Generic.List[string]]::new()
        $Mailboxes = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'CASMailbox' -CollectorType 'CASMailboxes' -Fields @('Guid', 'ExternalDirectoryObjectId', 'PrimarySmtpAddress', 'OwaMailboxPolicy'))
        if ($Mailboxes.Count -eq 0) { return @{ Current = $null; NoDataReason = 'the CAS mailboxes cache could not be collected for this tenant' } }
        foreach ($Mailbox in $Mailboxes) {
            if (-not $Mailbox.Guid) { continue }
            $OnAllowPolicy = "$($Mailbox.OwaMailboxPolicy)" -eq $AllowPolicyName
            $IsMember = $Mailbox.ExternalDirectoryObjectId -and $MemberIds.ContainsKey("$($Mailbox.ExternalDirectoryObjectId)")
            if ($IsMember -and -not $OnAllowPolicy) {
                $Missing.Add("$($Mailbox.PrimarySmtpAddress)")
                $MailboxWrites.Add(@{ Identity = "$($Mailbox.Guid)"; OwaMailboxPolicy = $AllowPolicyName })
            } elseif ($OnAllowPolicy -and -not $IsMember) {
                $Extra.Add("$($Mailbox.PrimarySmtpAddress)")
                $MailboxWrites.Add(@{ Identity = "$($Mailbox.Guid)"; OwaMailboxPolicy = "$($DefaultPolicy.Identity)" })
            }
        }
        $Missing.Sort([System.StringComparer]::OrdinalIgnoreCase)
        $Extra.Sort([System.StringComparer]::OrdinalIgnoreCase)
        $Expected['MailboxesMissingAllowPolicy'] = @()
        $Current['MailboxesMissingAllowPolicy'] = $Missing.ToArray()
        $Expected['MailboxesToRemoveFromAllowPolicy'] = @()
        $Current['MailboxesToRemoveFromAllowPolicy'] = $Extra.ToArray()
    }

    $Current['policyWrites'] = $PolicyWrites.ToArray()
    $Current['createAllowPolicy'] = $CreateAllowPolicy
    $Current['mailboxWrites'] = $MailboxWrites.ToArray()
    @{ Expected = [PSCustomObject]$Expected; Current = [PSCustomObject]$Current }
}
