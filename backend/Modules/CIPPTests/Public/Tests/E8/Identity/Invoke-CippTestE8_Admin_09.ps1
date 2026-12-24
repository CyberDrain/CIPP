function Invoke-CippTestE8_Admin_09 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Restrict Admin Privileges, ML3) - PIM activation requires MFA and justification
    .DESCRIPTION
    Checks the PIM activation settings of every role Microsoft marks as privileged. MFA counts as required when the
    role requires Azure MFA or a Conditional Access authentication context on activation.
    #>
    param($Tenant)
    $Common = @{ TenantFilter = $Tenant; TestId = 'E8_Admin_09'; TestType = 'Identity'; Name = 'PIM activation requires MFA and justification'; Risk = 'High'; UserImpact = 'Medium'; ImplementationEffort = 'Low'; Category = 'E8 ML3 - Restrict Admin Privileges' }
    try {
        if (-not (Test-CIPPStandardLicense -StandardName 'E8_Admin_09' -TenantFilter $Tenant -Preset PIM -SkipLog)) {
            Add-CippTestResult @Common -Status 'Unlicensed' -ResultMarkdown 'This tenant is not licensed for Privileged Identity Management. Required capabilities: AAD_PREMIUM_P2, Entra_Identity_Governance.'
            return
        }
        $Policies = Get-CIPPTestData -TenantFilter $Tenant -Type 'RoleManagementPolicies'
        $RoleDefinitions = Get-CIPPTestData -TenantFilter $Tenant -Type 'RoleDefinitions'
        if (-not $Policies -or -not $RoleDefinitions) {
            Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'PIM role settings or role definitions not found in the cache. PIM role settings need Microsoft Entra ID P2; refresh the cache for this tenant.'
            return
        }

        $PrivilegedRoles = @{}
        foreach ($Role in $RoleDefinitions) {
            if ($Role.isPrivileged -eq $true) { $PrivilegedRoles[[string]$Role.templateId] = $Role.displayName }
        }

        $Checked = 0
        $Failing = foreach ($Policy in $Policies) {
            $RoleName = $PrivilegedRoles[[string]$Policy.roleDefinitionId]
            if (-not $RoleName) { continue }
            $Checked++
            $Enablement = $null
            $AuthContext = $null
            foreach ($Rule in @($Policy.rules)) {
                if ($Rule.id -eq 'Enablement_EndUser_Assignment') { $Enablement = $Rule }
                elseif ($Rule.id -eq 'AuthenticationContext_EndUser_Assignment') { $AuthContext = $Rule }
            }
            $Mfa = @($Enablement.enabledRules) -contains 'MultiFactorAuthentication' -or $AuthContext.isEnabled -eq $true
            $Justification = @($Enablement.enabledRules) -contains 'Justification'
            if (-not ($Mfa -and $Justification)) {
                "| $RoleName | $(if ($Mfa) { '✅' } else { '❌' }) | $(if ($Justification) { '✅' } else { '❌' }) |"
            }
        }

        if ($Checked -eq 0) {
            $Status = 'Failed'
            $Result = 'No PIM role settings were found for any privileged role.'
        } elseif (-not $Failing) {
            $Status = 'Passed'
            $Result = "All $Checked privileged roles require MFA and a justification to activate."
        } else {
            $Status = 'Failed'
            $Result = "$(@($Failing).Count) of $Checked privileged roles do not require both MFA and a justification to activate. Set them in PIM > Microsoft Entra roles > Settings.`n`n| Role | MFA | Justification |`n| :--- | :---: | :---: |`n$($Failing -join "`n")"
        }
        Add-CippTestResult @Common -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
