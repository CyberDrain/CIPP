# A capabilities lookup that failed moments ago is memoised as a string; the licence check must reuse it
# instead of calling Get-CIPPTenantCapabilities (and throwing) again for every standard and test.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Write-LogMessage { param($API, $tenant, $message, $sev) }
    function Set-CIPPStandardsCompareField { param($FieldName, $FieldValue, $Tenant, $LicenseAvailable) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-CIPPStandardLicense.ps1')
}

Describe 'Test-CIPPStandardLicense known failure' {
    BeforeEach {
        Mock Get-CIPPTenantCapabilities { throw 'should not be called' }
        Mock Write-LogMessage {}
        Mock Set-CIPPStandardsCompareField {}
        $script:CIPPTenantCapabilitiesCache = @{
            'contoso.onmicrosoft.com' = @{ Error = 'AADSTS50020: no token'; Expires = [datetime]::UtcNow.AddMinutes(2) }
        }
    }
    AfterEach { $script:CIPPTenantCapabilitiesCache = $null }

    It 'returns false from the memoised error without a new lookup' {
        Test-CIPPStandardLicense -StandardName 'X' -TenantFilter 'contoso.onmicrosoft.com' -Preset Intune | Should -BeFalse
        Should -Invoke Get-CIPPTenantCapabilities -Times 0
        Should -Invoke Set-CIPPStandardsCompareField -Times 1 -ParameterFilter { $FieldValue -like '*AADSTS50020: no token*' }
    }

    It 'looks up again once the memoised error has expired' {
        $script:CIPPTenantCapabilitiesCache['contoso.onmicrosoft.com'].Expires = [datetime]::UtcNow.AddMinutes(-1)
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ INTUNE_A = $true } }
        Test-CIPPStandardLicense -StandardName 'X' -TenantFilter 'contoso.onmicrosoft.com' -Preset Intune -SkipLog | Should -BeTrue
        Should -Invoke Get-CIPPTenantCapabilities -Times 1
    }
}
