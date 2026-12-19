function Invoke-CippTestCIS_6_2_1 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (6.2.1) - All forms of mail forwarding SHALL be blocked and/or disabled
    #>
    param($Tenant)

    try {
        $Outbound = Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoHostedOutboundSpamFilterPolicy'
        $RemoteDomain = Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoRemoteDomain'

        if (-not $Outbound) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_6_2_1' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'ExoHostedOutboundSpamFilterPolicy cache not found.' -Risk 'High' -Name 'All forms of mail forwarding are blocked and/or disabled' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'Data Protection'
            return
        }

        $Default = $Outbound.Where({ $_.IsDefault -eq $true }, 'First')[0]
        if (-not $Default) { $Default = @($Outbound)[0] }

        $AutoForwardOff = $Default.AutoForwardingMode -eq 'Off'

        $RemoteDefault = $RemoteDomain.Where({ $_.Name -eq 'Default' }, 'First')[0]
        $RemoteForwardOff = -not $RemoteDefault -or $RemoteDefault.AutoForwardEnabled -eq $false

        $RedirectRules = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoTransportRules').Where({ $_.State -eq 'Enabled' -and $_.RedirectMessageTo })
        $ExternalRedirects = [System.Collections.Generic.List[string]]::new()
        if ($RedirectRules) {
            $Accepted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Domain in Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoAcceptedDomains') {
                if ($Domain.DomainName) { $null = $Accepted.Add($Domain.DomainName) }
            }
            if ($Accepted.Count -eq 0) {
                Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_6_2_1' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'ExoAcceptedDomains cache not found, so transport rule redirects cannot be checked. Please refresh the cache for this tenant.' -Risk 'High' -Name 'All forms of mail forwarding are blocked and/or disabled' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'Data Protection'
                return
            }
            foreach ($Rule in $RedirectRules) {
                $External = @($Rule.RedirectMessageTo).Where({ "$_" -match '@' -and -not $Accepted.Contains(("$_" -split '@')[-1]) })
                if ($External) { $ExternalRedirects.Add("- Transport rule '$($Rule.Name)' redirects to $($External -join ', ')") }
            }
        }

        if ($AutoForwardOff -and $RemoteForwardOff -and $ExternalRedirects.Count -eq 0) {
            $Status = 'Passed'
            $Result = 'Auto-forwarding is blocked at the outbound spam filter (AutoForwardingMode: Off), disabled on the default remote domain, and no enabled transport rule redirects mail to an external domain.'
        } else {
            $Status = 'Failed'
            $Result = "Mail forwarding is not fully blocked.`n`n- Outbound spam filter AutoForwardingMode: $($Default.AutoForwardingMode)`n- Default remote domain AutoForwardEnabled: $($RemoteDefault.AutoForwardEnabled)"
            if ($ExternalRedirects.Count) { $Result += "`n" + ($ExternalRedirects -join "`n") }
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_6_2_1' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'High' -Name 'All forms of mail forwarding are blocked and/or disabled' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'Data Protection'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_6_2_1' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'High' -Name 'All forms of mail forwarding are blocked and/or disabled' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'Data Protection'
    }
}
