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

        $Problems = [System.Collections.Generic.List[string]]::new()
        if (-not $AutoForwardOff) { $Problems.Add("- Outbound spam filter AutoForwardingMode: $($Default.AutoForwardingMode)") }
        if (-not $RemoteForwardOff) { $Problems.Add("- Default remote domain AutoForwardEnabled: $($RemoteDefault.AutoForwardEnabled)") }

        # Missing evidence only matters when nothing else already fails the control
        $Unknown = $null
        $Rules = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoTransportRules').Where({ $_ })
        if (-not $Rules) {
            $RuleCount = Get-CIPPDbItem -TenantFilter $Tenant -Type 'ExoTransportRules' -CountsOnly
            if ($RuleCount.DataCount -ne 0) { $Unknown = 'ExoTransportRules cache not found.' }
        }
        $RedirectRules = $Rules.Where({ $_.State -eq 'Enabled' -and $_.RedirectMessageTo })
        if ($RedirectRules) {
            $Accepted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Domain in Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoAcceptedDomains') {
                if ($Domain.DomainName) { $null = $Accepted.Add($Domain.DomainName) }
            }
            if ($Accepted.Count -eq 0) {
                $Unknown = 'ExoAcceptedDomains cache not found, so transport rule redirects cannot be checked.'
            } else {
                foreach ($Rule in $RedirectRules) {
                    $External = @($Rule.RedirectMessageTo).Where({ "$_" -match '@' -and -not $Accepted.Contains(("$_" -split '@')[-1]) })
                    if ($External) { $Problems.Add("- Transport rule '$($Rule.Name)' redirects to $($External -join ', ')") }
                }
            }
        }

        if ($Problems.Count) {
            $Status = 'Failed'
            $Result = "Mail forwarding is not fully blocked.`n`n" + ($Problems -join "`n")
        } elseif ($Unknown) {
            $Status = 'Skipped'
            $Result = "$Unknown Please refresh the cache for this tenant."
        } else {
            $Status = 'Passed'
            $Result = 'Auto-forwarding is blocked at the outbound spam filter (AutoForwardingMode: Off), disabled on the default remote domain, and no enabled transport rule redirects mail to an external domain.'
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_6_2_1' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'High' -Name 'All forms of mail forwarding are blocked and/or disabled' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'Data Protection'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_6_2_1' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'High' -Name 'All forms of mail forwarding are blocked and/or disabled' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'Data Protection'
    }
}
