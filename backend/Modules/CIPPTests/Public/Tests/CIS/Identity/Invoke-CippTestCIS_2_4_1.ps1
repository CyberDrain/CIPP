function Invoke-CippTestCIS_2_4_1 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (2.4.1) - Priority account protection SHALL be enabled and configured
    #>
    param($Tenant)

    $Meta = @{ TenantFilter = $Tenant; TestId = 'CIS_2_4_1'; TestType = 'Identity'; Risk = 'Medium'; Name = 'Priority account protection is enabled and configured'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Email Protection' }

    try {
        # Test-CIPPStandardLicense answers false when the lookup fails, so a failed lookup is surfaced here first
        $null = Get-CIPPTenantCapabilities -TenantFilter $Tenant -ErrorAction Stop
        if (-not (Test-CIPPStandardLicense -StandardName 'CIS_2_4_1' -TenantFilter $Tenant -RequiredCapabilities 'THREAT_INTELLIGENCE', 'THREAT_INTELLIGENCE_GOV' -SkipLog)) {
            Add-CippTestResult @Meta -Status 'Unlicensed' -ResultMarkdown 'This tenant is not licensed for Microsoft Defender for Office 365 Plan 2. Required capabilities: THREAT_INTELLIGENCE, THREAT_INTELLIGENCE_GOV.'
            return
        }

        $Settings = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoEmailTenantSettings').Where({ $_ }, 'First')[0]
        $Alerts = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoProtectionAlert').Where({ $_ })
        # No alert policy at all is a finding once the collection is recorded as empty
        $Missing = if (-not $Settings) {
            'ExoEmailTenantSettings'
        } elseif (-not $Alerts -and (Get-CIPPDbItem -TenantFilter $Tenant -Type 'ExoProtectionAlert' -CountsOnly).DataCount -ne 0) {
            'ExoProtectionAlert'
        }
        if ($Missing) {
            Add-CippTestResult @Meta -Status 'Skipped' -ResultMarkdown "$Missing cache not found. Please refresh the cache for this tenant."
            return
        }

        # The CIS audit: an enabled, high severity, inbound alert policy for priority accounts that notifies a mailbox
        $Compliant = $Alerts.Where({
                (@($_.RecipientTags) -match 'Priority account') -and
                $_.Severity -eq 'High' -and
                $_.Filter -match "Mail\.Direction -eq 'Inbound'" -and
                $_.NotificationEnabled -eq $true -and
                (@($_.NotifyUser) -match '^[^@\s]+@[^@\s]+\.[^@\s]+$') -and
                $_.Disabled -eq $false
            })

        $Problems = @(
            if ($Settings.EnablePriorityAccountProtection -ne $true) { '- Priority account protection is off (EnablePriorityAccountProtection)' }
            foreach ($ThreatType in 'Malware', 'Phish') {
                if ($Compliant.ThreatType -notcontains $ThreatType) { "- No compliant alert policy for priority accounts with ThreatType $ThreatType" }
            }
        )

        if (-not $Problems) {
            $Status = 'Passed'
            $Result = "Priority account protection is on and these alert policies monitor priority accounts for malware and phishing:`n`n" + (($Compliant | ForEach-Object { "- $($_.Name)" }) -join "`n") + "`n`nThe members of the Priority account tag are not checked."
        } else {
            $Status = 'Failed'
            $Result = "Priority account protection is not fully configured:`n`n" + ($Problems -join "`n") + "`n`nA compliant alert policy has the recipient tag 'Priority account', severity High, mail direction Inbound, email notifications on with a recipient, and is enabled."
        }

        Add-CippTestResult @Meta -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Meta -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
