function Invoke-CippTestCIS_5_1_8_1 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.1.8.1) - Password hash sync SHALL be enabled for hybrid deployments
    #>
    param($Tenant)

    try {
        $Org = Get-CIPPTestData -TenantFilter $Tenant -Type 'Organization'

        if (-not $Org) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_1_8_1' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'Organization cache not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'Password hash sync is enabled for hybrid deployments' -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Identity'
            return
        }

        if (@($Org)[0].onPremisesSyncEnabled -ne $true) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_1_8_1' -TestType 'Identity' -Status 'Passed' -ResultMarkdown 'Tenant is cloud-only (onPremisesSyncEnabled: false) — recommendation does not apply.' -Risk 'Medium' -Name 'Password hash sync is enabled for hybrid deployments' -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Identity'
            return
        }

        # The sync configuration itself needs a Graph permission CIPP does not hold; Secure Score grades the same setting.
        $Latest = $null
        foreach ($Score in @(Get-CIPPTestData -TenantFilter $Tenant -Type 'SecureScore')) {
            if ($Score.createdDateTime -and ($null -eq $Latest -or [datetime]$Score.createdDateTime -gt [datetime]$Latest.createdDateTime)) { $Latest = $Score }
        }
        $Control = @($Latest.controlScores).Where({ $_.controlName -eq 'PasswordHashSync' }, 'First')[0]
        $Evaluated = if ($Control.lastSynced) { '{0:yyyy-MM-dd}' -f [datetime]$Control.lastSynced } else { 'unknown' }

        if (-not $Control) {
            $Status = 'Skipped'
            $Result = @'
Tenant has on-premises sync enabled, but Secure Score holds no password hash sync result for it yet. Verify manually:

```powershell
# On the Entra Connect Sync server:
Get-ADSyncAADCompanyFeature
```

`PasswordHashSync` should be `True`.
'@
        } elseif ("$($Control.on)" -eq 'true') {
            $Status = 'Passed'
            $Result = "Password hash sync is enabled (Secure Score, last evaluated $Evaluated)."
        } else {
            $Federated = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'Domains').Where({ $_.authenticationType -eq 'Federated' })
            if ($Federated.Count -gt 0) {
                $Status = 'Skipped'
                $Result = "Password hash sync is not enabled (Secure Score, last evaluated $Evaluated), but the tenant has federated domains, which CIS excludes from this recommendation. Verify that every synced user signs in through one of them: $($Federated.id -join ', ')."
            } else {
                $Status = 'Failed'
                $Result = "Password hash sync is not enabled (Secure Score, last evaluated $Evaluated). Enable it in Entra Connect Sync on the on-premises server."
            }
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_1_8_1' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'Password hash sync is enabled for hybrid deployments' -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Identity'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_1_8_1' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'Password hash sync is enabled for hybrid deployments' -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Identity'
    }
}
