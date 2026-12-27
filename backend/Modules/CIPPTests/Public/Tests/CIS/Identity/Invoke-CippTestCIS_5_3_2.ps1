function Invoke-CippTestCIS_5_3_2 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.3.2) - 'Access reviews' for Guest Users SHALL be configured
    #>
    param($Tenant)

    try {
        $Definitions = Get-CIPPTestData -TenantFilter $Tenant -Type 'AccessReviewDefinitions'

        if (-not $Definitions -and -not (Get-CIPPDbItem -TenantFilter $Tenant -Type 'AccessReviewDefinitions' -CountsOnly)) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_2' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'AccessReviewDefinitions cache not found. Access reviews need Microsoft Entra ID Governance or Entra ID P2; refresh the cache for this tenant.' -Risk 'Medium' -Name "'Access reviews' for Guest Users are configured" -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'External Collaboration'
            return
        }

        # The filter can be URL-encoded (userType+eq+'Guest', userType%20eq%20%27Guest%27).
        $GuestReviews = @($Definitions).Where({
                $_ -and [uri]::UnescapeDataString("$(@($_.scope.query; $_.scope.resourceScopes.query; $_.scope.principalScopes.query))".Replace('+', ' ')) -match "userType\s+eq\s+'Guest'"
            })

        $Compliant = [System.Collections.Generic.List[string]]::new()
        $Rows = foreach ($Review in $GuestReviews) {
            $Gaps = @(Get-CippAccessReviewGap -Definition $Review -DefaultDecision 'Deny')
            if ($Gaps.Count -eq 0) { $Compliant.Add($Review.displayName) }
            "| $(ConvertTo-CippMarkdownCell $Review.displayName) | $($Review.status) | $(if ($Gaps.Count) { $Gaps -join '; ' } else { 'None' }) |"
        }

        if ($GuestReviews.Count -eq 0) {
            $Status = 'Failed'
            $Result = 'No access review scoped to guest users was found.'
        } else {
            $Status = if ($Compliant.Count -gt 0) { 'Passed' } else { 'Failed' }
            $Summary = if ($Compliant.Count -gt 0) {
                "$($Compliant.Count) of $($GuestReviews.Count) guest access review(s) meet every CIS setting."
            } else {
                "None of the $($GuestReviews.Count) guest access review(s) meets every CIS setting."
            }
            $Result = "$Summary`n`n| Review | Status | Settings not met |`n| :--- | :--- | :--- |`n$($Rows -join "`n")"
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_2' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name "'Access reviews' for Guest Users are configured" -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'External Collaboration'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_2' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name "'Access reviews' for Guest Users are configured" -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'External Collaboration'
    }
}
