function Invoke-CippTestCIS_5_3_3 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.3.3) - 'Access reviews' for privileged roles SHALL be configured
    #>
    param($Tenant)

    try {
        $Definitions = Get-CIPPTestData -TenantFilter $Tenant -Type 'AccessReviewDefinitions'

        if (-not $Definitions -and -not (Get-CIPPDbItem -TenantFilter $Tenant -Type 'AccessReviewDefinitions' -CountsOnly)) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_3' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'AccessReviewDefinitions cache not found. Access reviews need Microsoft Entra ID Governance or Entra ID P2; refresh the cache for this tenant.' -Risk 'High' -Name "'Access reviews' for privileged roles are configured" -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Privileged Access'
            return
        }

        $Roles = [ordered]@{
            'Global Administrator'          = '62e90394-69f5-4237-9190-012177145e10'
            'Privileged Role Administrator' = 'e8611ab8-c189-46e8-94e1-60213ab1f814'
            'Exchange Administrator'        = '29232cdf-9323-42fd-ade2-1d097af3e4de'
            'SharePoint Administrator'      = 'f28a1f50-f6e7-4571-818b-6a12f2af6b6c'
            'Teams Administrator'           = '69091246-20e8-4a56-aa4d-066075b2a7a8'
            'Security Administrator'        = '194ae4cb-b126-40b2-bd5b-6091b380977d'
        }

        $Uncovered = 0
        $Rows = foreach ($Role in $Roles.GetEnumerator()) {
            # Of a role's reviews, report the one closest to compliant.
            $Best = $null
            foreach ($Review in @($Definitions)) {
                if (-not $Review -or -not @($Review.scope.query; $Review.scope.resourceScopes.query).Where({ $_ -match "roleDefinitions/$($Role.Value)(\W|$)" }, 'First')) { continue }
                # Whole paths only: a filtered scope such as /users?$filter=(userType eq 'Guest') does not cover everyone.
                $Principals = @($Review.scope.principalScopes.query).ForEach({ "$_" -replace '^/(v1\.0|beta)(?=/)' -replace '/$' })
                $Gaps = @(
                    if ($Principals -notcontains '/users' -or $Principals -notcontains '/groups') { 'does not cover all users and groups' }
                    Get-CippAccessReviewGap -Definition $Review -DefaultDecision 'None'
                )
                if (-not $Best -or $Gaps.Count -lt $Best.Gaps.Count) { $Best = @{ Review = $Review; Gaps = $Gaps } }
            }

            if (-not $Best) {
                $Uncovered++
                "| $($Role.Key) | No access review | |"
            } else {
                if ($Best.Gaps.Count) { $Uncovered++ }
                "| $($Role.Key) | $(ConvertTo-CippMarkdownCell $Best.Review.displayName) ($($Best.Review.status)) | $(if ($Best.Gaps.Count) { $Best.Gaps -join '; ' } else { 'None' }) |"
            }
        }

        $Status = if ($Uncovered -eq 0) { 'Passed' } else { 'Failed' }
        $Summary = if ($Uncovered -eq 0) {
            'All 6 privileged roles have an access review that meets every CIS setting.'
        } else {
            "$Uncovered of 6 privileged roles have no access review that meets every CIS setting."
        }
        $Result = "$Summary`n`n| Role | Review | Settings not met |`n| :--- | :--- | :--- |`n$($Rows -join "`n")"

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_3' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'High' -Name "'Access reviews' for privileged roles are configured" -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Privileged Access'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_3' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'High' -Name "'Access reviews' for privileged roles are configured" -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Privileged Access'
    }
}
