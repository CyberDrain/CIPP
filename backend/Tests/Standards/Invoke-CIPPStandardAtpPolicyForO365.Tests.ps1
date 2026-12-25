# Safe Documents needs the SAFEDOCS service plan, which Defender for Office 365 does not include: a tenant
# without it is neither graded on EnableSafeDocs / AllowSafeDocsOpen nor sent them.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) }
    function New-ExoRequest { [CmdletBinding()] param($cmdlet, $cmdParams, $tenantid, $useSystemMailbox) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Write-StandardsAlert { [CmdletBinding()] param($message, $object, $tenant, $standardName, $standardId) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $FieldValue, $CurrentValue, $ExpectedValue, $TenantFilter, $LicenseAvailable) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-CIPPStandardLicense.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardAtpPolicyForO365.ps1')

    function Invoke-Atp {
        param([string[]]$Plans, $Current)
        $script:Capabilities = [PSCustomObject]@{ SHAREPOINTSTANDARD = $true }
        foreach ($Plan in $Plans) { $script:Capabilities | Add-Member -NotePropertyName $Plan -NotePropertyValue $true }
        $script:Current = $Current
        Invoke-CIPPStandardAtpPolicyForO365 -Tenant 'contoso.com' -Settings ([PSCustomObject]@{ remediate = $true; alert = $true; report = $true; AllowSafeDocsOpen = $false })
    }
}

Describe 'AtpPolicyForO365 standard Safe Documents licensing' {
    BeforeEach {
        $script:Sent = [System.Collections.Generic.List[object]]::new()
        Mock Get-CIPPTenantCapabilities { $script:Capabilities }
        Mock New-ExoRequest { if ($cmdlet -eq 'Set-AtpPolicyForO365') { $script:Sent.Add($cmdParams) } else { $script:Current } }
        Mock Write-LogMessage { }
        Mock Write-StandardsAlert { }
        Mock Set-CIPPStandardsCompareField { $script:Expected = $ExpectedValue; $script:Found = $CurrentValue }
    }

    It 'is correct without SAFEDOCS when Defender for SharePoint is on' {
        Invoke-Atp -Plans 'ATP_ENTERPRISE' -Current ([PSCustomObject]@{ EnableATPForSPOTeamsODB = $true; EnableSafeDocs = $false; AllowSafeDocsOpen = $true })

        $script:Sent.Count | Should -Be 0
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
        $script:Expected.PSObject.Properties.Name | Should -BeExactly 'EnableATPForSPOTeamsODB'
        $script:Found.PSObject.Properties.Name | Should -BeExactly 'EnableATPForSPOTeamsODB'
    }

    It 'writes only Defender for SharePoint without SAFEDOCS' {
        Invoke-Atp -Plans 'ATP_ENTERPRISE' -Current ([PSCustomObject]@{ EnableATPForSPOTeamsODB = $false; EnableSafeDocs = $false; AllowSafeDocsOpen = $false })

        $script:Sent.Count | Should -Be 1
        $script:Sent[0].Keys | Should -BeExactly 'EnableATPForSPOTeamsODB'
    }

    It 'grades and writes all three settings with SAFEDOCS' {
        Invoke-Atp -Plans 'ATP_ENTERPRISE', 'SAFEDOCS' -Current ([PSCustomObject]@{ EnableATPForSPOTeamsODB = $true; EnableSafeDocs = $false; AllowSafeDocsOpen = $false })

        $script:Sent.Count | Should -Be 1
        $script:Sent[0].Keys | Sort-Object | Should -BeExactly @('AllowSafeDocsOpen', 'EnableATPForSPOTeamsODB', 'EnableSafeDocs')
        Should -Invoke Write-StandardsAlert -Times 1 -Exactly
        $script:Expected.PSObject.Properties.Name | Should -BeExactly @('EnableATPForSPOTeamsODB', 'EnableSafeDocs', 'AllowSafeDocsOpen')
    }
}
