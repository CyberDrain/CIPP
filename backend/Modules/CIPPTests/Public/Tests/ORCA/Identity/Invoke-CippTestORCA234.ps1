function Invoke-CippTestORCA234 {
    <#
    .SYNOPSIS
    Click through is disabled for Safe Documents
    #>
    param($Tenant)

    try {
        if ((Get-CIPPTenantCapabilities -TenantFilter $Tenant -ErrorAction Stop).SAFEDOCS -ne $true) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'ORCA234' -TestType 'Identity' -Status 'Unlicensed' -ResultMarkdown 'This tenant is not licensed for Safe Documents. Required capability: SAFEDOCS.' -Risk 'Medium' -Name 'Click through is disabled for Safe Documents' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'Safe Attachments'
            return
        }

        $AtpPolicy = Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoAtpPolicyForO365'

        if (-not $AtpPolicy) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'ORCA234' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'No data found in the database. Data collection for this tenant may not have completed yet - refresh the cache and try again.' -Risk 'Medium' -Name 'Click through is disabled for Safe Documents' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'Safe Attachments'
            return
        }

        $Policy = @($AtpPolicy)[0]

        if ($Policy.AllowSafeDocsOpen -eq $false) {
            $Status = 'Passed'
            $Result = [System.Text.StringBuilder]::new("Click through is disabled for Safe Documents.`n`n")
            $null = $Result.Append("**AllowSafeDocsOpen:** $($Policy.AllowSafeDocsOpen)")
        } else {
            $Status = 'Failed'
            $Result = [System.Text.StringBuilder]::new("Click through is enabled for Safe Documents.`n`n")
            $null = $Result.Append("**AllowSafeDocsOpen:** $($Policy.AllowSafeDocsOpen)")
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'ORCA234' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'Click through is disabled for Safe Documents' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'Safe Attachments'

    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Tests' -tenant $Tenant -message "Failed to run test: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
        Add-CippTestResult -TenantFilter $Tenant -TestId 'ORCA234' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'Click through is disabled for Safe Documents' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'Safe Attachments'
    }
}
