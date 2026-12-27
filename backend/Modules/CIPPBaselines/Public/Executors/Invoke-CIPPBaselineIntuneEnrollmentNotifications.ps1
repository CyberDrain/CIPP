function Invoke-CIPPBaselineIntuneEnrollmentNotifications {
    <#
    .SYNOPSIS
        IntuneEnrollmentNotifications executor: creates the missing email enrollment notifications
        and assigns unassigned ones to all licensed users.
    .DESCRIPTION
        Creating the enrollment configuration makes Intune create its email template; the subject and
        message are then added to that template, the same two calls the Intune admin center makes. Continues past a failed platform and throws only when
        every item failed.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Base = 'https://graph.microsoft.com/beta/deviceManagement'
    $AssignBody = ConvertTo-Json -Compress -Depth 5 -InputObject @{
        enrollmentConfigurationAssignments = @(@{ target = @{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' } })
    }
    $Failures = [System.Collections.Generic.List[string]]::new()
    $Total = 0

    foreach ($Platform in @($Current.platformsToCreate)) {
        if (-not $Platform) { continue }
        $Total++
        try {
            $Configuration = New-GraphPostRequest -tenantid $TenantFilter -uri "$Base/deviceEnrollmentConfigurations" -type POST -body (ConvertTo-Json -Compress -InputObject @{
                    '@odata.type'         = '#microsoft.graph.deviceEnrollmentNotificationConfiguration'
                    displayName           = "CIPP enrollment notification - $Platform"
                    description           = ''
                    platformType          = $Platform
                    defaultLocale         = 'en-US'
                    roleScopeTagIds       = @('0')
                    brandingOptions       = 'none'
                    # The all-zero id asks Intune to create the email template; the response names it as Email_<templateId>.
                    notificationTemplates = @('email_00000000-0000-0000-0000-000000000000')
                })
            try {
                $TemplateId = "$(@($Configuration.notificationTemplates).Where({ "$_" -like 'Email_*' }, 'First')[0])".Substring(6)
                $null = New-GraphPostRequest -tenantid $TenantFilter -uri "$Base/notificationMessageTemplates/$TemplateId/localizedNotificationMessages" -type POST -body (ConvertTo-Json -Compress -InputObject @{
                        locale          = 'en-US'
                        isDefault       = $true
                        subject         = "$($Remediate.subject)"
                        messageTemplate = "$($Remediate.message)"
                    })
            } catch {
                # Without its message the notification must not stay behind: the next run would only assign it.
                $MessageError = $_
                try {
                    $null = New-GraphPostRequest -tenantid $TenantFilter -uri "$Base/deviceEnrollmentConfigurations/$($Configuration.id)" -type DELETE
                } catch {
                    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Could not remove the incomplete $Platform enrollment notification $($Configuration.id): $($_.Exception.Message)" -sev Warning
                }
                throw $MessageError
            }
            $null = New-GraphPostRequest -tenantid $TenantFilter -uri "$Base/deviceEnrollmentConfigurations/$($Configuration.id)/assign" -type POST -body $AssignBody
            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Created and assigned the $Platform enrollment notification" -sev Info
        } catch {
            $Failures.Add("$Platform`: $($_.Exception.Message)")
        }
    }

    foreach ($Id in @($Current.notificationIdsToAssign)) {
        if (-not $Id) { continue }
        $Total++
        try {
            $null = New-GraphPostRequest -tenantid $TenantFilter -uri "$Base/deviceEnrollmentConfigurations/$Id/assign" -type POST -body $AssignBody
            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Assigned enrollment notification $Id to all licensed users" -sev Info
        } catch {
            $Failures.Add("$Id`: $($_.Exception.Message)")
        }
    }

    if ($Failures.Count -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Enrollment notifications: $($Failures.Count) of $Total failed: $($Failures -join '; ')" -sev Error
        if ($Failures.Count -eq $Total) { throw "Enrollment notifications failed: $($Failures -join '; ')" }
    }
}
