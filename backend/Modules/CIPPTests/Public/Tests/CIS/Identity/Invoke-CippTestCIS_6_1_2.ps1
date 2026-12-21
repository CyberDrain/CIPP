function Invoke-CippTestCIS_6_1_2 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (6.1.2) - Mailbox audit actions SHALL be configured
    #>
    param($Tenant)

    $Meta = @{ TenantFilter = $Tenant; TestId = 'CIS_6_1_2'; TestType = 'Identity'; Risk = 'High'; Name = 'Mailbox audit actions are configured'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Audit & Compliance' }

    try {
        $Mailboxes = Get-CIPPTestData -TenantFilter $Tenant -Type 'Mailboxes'

        if (-not $Mailboxes) {
            Add-CippTestResult @Meta -Status 'Skipped' -ResultMarkdown 'Mailboxes cache not found.'
            return
        }

        # A sign-in type still in DefaultAuditSet is managed by Microsoft and passes. A customised one
        # must hold the CIS action list. AuditEnabled is not graded: Exchange ignores it on user
        # mailboxes while auditing is on for the organisation (CIS 6.1.1).
        $Required = @{
            Admin    = @('ApplyRecord', 'Copy', 'Create', 'FolderBind', 'HardDelete', 'MailItemsAccessed', 'Move', 'MoveToDeletedItems', 'SendAs', 'SendOnBehalf', 'Send', 'SoftDelete', 'Update', 'UpdateCalendarDelegation', 'UpdateFolderPermissions', 'UpdateInboxRules')
            Delegate = @('ApplyRecord', 'Create', 'FolderBind', 'HardDelete', 'Move', 'MailItemsAccessed', 'MoveToDeletedItems', 'SendAs', 'SendOnBehalf', 'SoftDelete', 'Update', 'UpdateFolderPermissions', 'UpdateInboxRules')
            Owner    = @('ApplyRecord', 'Create', 'HardDelete', 'MailboxLogin', 'Move', 'MailItemsAccessed', 'MoveToDeletedItems', 'Send', 'SoftDelete', 'Update', 'UpdateCalendarDelegation', 'UpdateFolderPermissions', 'UpdateInboxRules')
        }

        $UserCount = 0
        $Failures = [System.Collections.Generic.List[string]]::new()
        foreach ($Mailbox in $Mailboxes) {
            if ($Mailbox.RecipientTypeDetails -ne 'UserMailbox') { continue }
            $UserCount++
            $DefaultSet = "$($Mailbox.DefaultAuditSet)"
            $Gaps = foreach ($SignInType in 'Admin', 'Delegate', 'Owner') {
                if ($DefaultSet -match $SignInType) { continue }
                $Actual = @($Mailbox."Audit$SignInType")
                $Missing = $Required[$SignInType].Where({ $_ -notin $Actual })
                if ($Missing) { "$SignInType missing $($Missing -join ', ')" }
            }
            if ($Gaps) { $Failures.Add("- $($Mailbox.UPN): $(@($Gaps) -join '; ')") }
        }

        if ($Failures.Count -eq 0) {
            $Status = 'Passed'
            $Result = "All $UserCount user mailbox(es) use the Microsoft default audit actions or a customised set that holds the CIS actions."
        } else {
            $Status = 'Failed'
            $Shown = $Failures.GetRange(0, [Math]::Min(50, $Failures.Count))
            $Result = "$($Failures.Count) of $UserCount user mailbox(es) have customised audit actions that lack CIS actions:`n`n" + ($Shown -join "`n")
            if ($Failures.Count -gt 50) { $Result += "`n- ...and $($Failures.Count - 50) more" }
        }

        Add-CippTestResult @Meta -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Meta -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
