function Invoke-CippTestE8_PatchOS_05 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Patch Operating Systems, ML2) - A Windows Feature Update profile is configured
    #>
    param($Tenant)
    $TestId = 'E8_PatchOS_05'
    $Common = @{ TenantFilter = $Tenant; TestId = $TestId; TestType = 'Devices'; Name = 'A Windows Feature Update profile is configured'; Risk = 'Medium'; UserImpact = 'Medium'; ImplementationEffort = 'Low'; Category = 'E8 ML2 - Patch Operating Systems' }
    try {
        $Profiles = Get-CIPPTestData -TenantFilter $Tenant -Type 'IntuneWindowsFeatureUpdateProfiles'
        if (-not $Profiles) {
            if (-not (Get-CIPPDbItem -TenantFilter $Tenant -Type 'IntuneWindowsFeatureUpdateProfiles' -CountsOnly)) {
                Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'Feature Update profiles not found in the cache. Refresh the cache for this tenant.'
            } else {
                Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown 'No Windows Feature Update profile exists in Intune. Create one that targets a supported Windows release and assign it to your Windows devices.'
            }
            return
        }

        $Now = [datetime]::UtcNow
        $Good = 0
        $Rows = foreach ($FeatureProfile in $Profiles) {
            $Assigned = $false
            foreach ($Assignment in @($FeatureProfile.assignments)) { if ($null -ne $Assignment) { $Assigned = $true; break } }
            $EndOfSupport = $FeatureProfile.endOfSupportDate -as [datetime]
            $Supported = $null -eq $EndOfSupport -or $EndOfSupport -gt $Now
            if ($Assigned -and $Supported) { $Good++ }
            $State = if (-not $Supported) { '❌ Release out of support' } elseif (-not $Assigned) { '❌ Not assigned' } else { '✅ Assigned' }
            $SupportText = if ($EndOfSupport) { $EndOfSupport.ToString('yyyy-MM-dd') } else { 'Unknown' }
            "| $(ConvertTo-CippMarkdownCell $FeatureProfile.displayName) | $($FeatureProfile.featureUpdateVersion) | $SupportText | $State |"
        }

        if ($Good -gt 0) {
            $Status = 'Passed'
            $Summary = "$Good Feature Update profile(s) target a supported Windows release and are assigned."
        } else {
            $Status = 'Failed'
            $Summary = 'No Feature Update profile both targets a supported Windows release and is assigned.'
        }
        Add-CippTestResult @Common -Status $Status -ResultMarkdown "$Summary`n`n| Profile | Release | End of support | State |`n| :--- | :--- | :--- | :--- |`n$($Rows -join "`n")"
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
