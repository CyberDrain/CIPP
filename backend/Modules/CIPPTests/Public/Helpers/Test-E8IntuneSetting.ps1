function Test-E8IntuneSetting {
    <#
    .SYNOPSIS
    Internal helper used by E8 tests to verify Windows Settings Catalog settings are configured with a compliant value and assigned.
    .DESCRIPTION
    Each requirement is a hashtable: Label (shown in the result), SettingId (regex on settingDefinitionId) and Value
    (regex on the choice value). Passed when every requirement is met by an assigned policy, Failed when a requirement is
    only configured with another value or left unassigned, otherwise Investigate: the setting may come from Group
    Policy or Cloud Policy, which CIPP cannot read.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Tenant,
        [Parameter(Mandatory)] [string] $TestId,
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [hashtable[]] $Requirements,
        [string] $TestType = 'Devices',
        [string] $NotFoundMarkdown = 'If this is delivered by Group Policy or another management tool, verify it there.',
        [string] $Risk = 'High',
        [string] $Category,
        [string] $UserImpact = 'Low',
        [string] $ImplementationEffort = 'Low'
    )

    $Common = @{ TenantFilter = $Tenant; TestId = $TestId; TestType = $TestType; Name = $Name; Risk = $Risk; UserImpact = $UserImpact; ImplementationEffort = $ImplementationEffort; Category = $Category }
    try {
        $ConfigPolicies = Get-CIPPTestData -TenantFilter $Tenant -Type 'IntuneConfigurationPolicies'
        if (-not $ConfigPolicies) {
            Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'No Intune Configuration Policies cached for this tenant.'
            return
        }

        $Policies = foreach ($Policy in $ConfigPolicies) {
            if ($Policy.platforms -notlike '*windows10*') { continue }
            $Assigned = $false
            foreach ($Assignment in @($Policy.assignments)) { if ($null -ne $Assignment) { $Assigned = $true; break } }
            @{ Name = $Policy.name; Assigned = $Assigned; Instances = @(Get-CippIntuneSettingInstance -Settings $Policy.settings) }
        }

        $Rows = [System.Collections.Generic.List[object]]::new()
        $Met = 0
        $Wrong = 0
        foreach ($Requirement in $Requirements) {
            $IsMet = $false
            $Found = $false
            foreach ($Policy in $Policies) {
                foreach ($Instance in $Policy.Instances) {
                    if ($Instance.settingDefinitionId -notmatch $Requirement.SettingId) { continue }
                    $Found = $true
                    $Value = [string]$Instance.choiceSettingValue.value
                    $Compliant = $Value -match $Requirement.Value
                    if ($Compliant -and $Policy.Assigned) { $IsMet = $true }
                    $State = if (-not $Compliant) { '❌ Other value' } elseif (-not $Policy.Assigned) { '❌ Not assigned' } else { '✅ Configured' }
                    $Rows.Add("| $($Requirement.Label) | $(ConvertTo-CippMarkdownCell $Policy.Name) | $State |")
                }
            }
            if ($IsMet) { $Met++ } elseif ($Found) { $Wrong++ } else { $Rows.Add("| $($Requirement.Label) | | ⚠️ Not configured in Intune |") }
        }

        $Status = if ($Met -eq $Requirements.Count) { 'Passed' } elseif ($Wrong -gt 0) { 'Failed' } else { 'Investigate' }
        $Summary = switch ($Status) {
            'Passed' { 'Every required setting is configured and assigned in Intune.' }
            'Failed' { 'A required setting is configured in Intune but set to another value or not assigned.' }
            default { "A required setting is not configured in any Intune Settings Catalog policy. $NotFoundMarkdown" }
        }
        $Result = "$Summary`n`n| Setting | Policy | State |`n| :--- | :--- | :--- |`n$($Rows -join "`n")"
        Add-CippTestResult @Common -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
