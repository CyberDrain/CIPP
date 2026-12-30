BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset) $true }
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { [CmdletBinding()] param($uri, $tenantid, $type, $body, $AsApp, $ContentType, $AddedHeaders) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-StandardsAlert { [CmdletBinding()] param($object, $tenant, $standardName, $standardId, $message) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardMDMScope.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CIPPStandardMDMScope' {
    BeforeEach {
        # The real function sorts the keys before it stores the values.
        $script:Sorted = { param($Value) ($Value.GetEnumerator() | Sort-Object Key | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; ' }
        Mock Set-CIPPStandardsCompareField { $script:Current = & $script:Sorted $CurrentValue; $script:Expected = & $script:Sorted $ExpectedValue }
        Mock Write-StandardsAlert { }
        Mock Write-LogMessage { }
        Mock New-GraphPostRequest { }
        $script:Info = [pscustomobject]@{
            termsOfUseUrl  = 'https://portal.manage.microsoft.com/TermsofUse.aspx'
            discoveryUrl   = 'https://enrollment.manage.microsoft.com/enrollmentserver/discovery.svc'
            complianceUrl  = 'https://portal.manage.microsoft.com/?portalAction=Compliance'
            appliesTo      = 'all'
            includedGroups = @()
        }
        Mock New-GraphGetRequest { $script:Info } -ParameterFilter { $uri -like '*mobileDeviceManagementPolicies*' }
        Mock New-GraphGetRequest { }
        $script:Settings = [pscustomobject]@{ appliesTo = 'all'; customGroup = $null; remediate = $false; alert = $true; report = $true }
    }

    It 'is compliant when the scope and the URLs are right' {
        # A group name left over from an earlier choice does not count for the All scope.
        $script:Settings.customGroup = 'Pilot'
        Invoke-CIPPStandardMDMScope -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be $script:Expected
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
    }

    It 'is non-compliant when <_> is wrong' -ForEach 'termsOfUseUrl', 'discoveryUrl', 'complianceUrl' {
        $script:Info.$_ = 'https://wrong.example'
        Invoke-CIPPStandardMDMScope -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Not -Be $script:Expected
        $script:Current | Should -BeLike '*wrong.example*'
        Should -Invoke Write-StandardsAlert -Times 1 -Exactly
    }

    It 'compares the custom group by membership: wanted [<Wanted>], included [<Groups>]' -ForEach @(
        @{ Wanted = 'Pilot'; Groups = @('Extra', 'Pilot'); Compliant = $true }
        @{ Wanted = 'Pilot'; Groups = @('Extra'); Compliant = $false }
        @{ Wanted = 'Pilot'; Groups = @(); Compliant = $false }
        @{ Wanted = 'Sales, Marketing'; Groups = @('Sales', 'Marketing'); Compliant = $false }
        @{ Wanted = ''; Groups = @(); Compliant = $false }
        @{ Wanted = $null; Groups = @(); Compliant = $false }
    ) {
        $script:Info.appliesTo = 'selected'
        $script:Info.includedGroups = @($Groups | ForEach-Object { [pscustomobject]@{ displayName = $_ } })
        $script:Settings.appliesTo = 'selected'
        $script:Settings.customGroup = $Wanted
        Invoke-CIPPStandardMDMScope -Tenant $script:Tenant -Settings $script:Settings
        ($script:Current -eq $script:Expected) | Should -Be $Compliant -Because "$script:Current vs $script:Expected"
        Should -Invoke Write-StandardsAlert -Times ([int](-not $Compliant)) -Exactly
    }

    Context 'custom group lookup' {
        BeforeEach {
            $script:Settings.appliesTo = 'selected'
            $script:Settings.customGroup = "Bob's devices"
            $script:Settings.remediate = $true
        }

        It 'escapes special characters in the group name' {
            $script:Settings.customGroup = "Bob's R&D #1"
            Mock New-GraphGetRequest { [pscustomobject]@{ id = 'group-1' } } -ParameterFilter { $uri -like "*displayName eq 'Bob%27%27s%20R%26D%20%231'" }
            Invoke-CIPPStandardMDMScope -Tenant $script:Tenant -Settings $script:Settings
            Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'POST' -and $body -like "*groups(*group-1*" }
        }

        It 'still alerts and reports when the group <Name>' -ForEach @(
            @{ Name = 'does not exist'; Lookup = { }; Logged = '*No group with that name*' }
            @{ Name = 'lookup fails'; Lookup = { throw 'HTTP 400' }; Logged = '*HTTP 400*' }
        ) {
            Mock New-GraphGetRequest $Lookup -ParameterFilter { $uri -like '*/groups?*' }
            Invoke-CIPPStandardMDMScope -Tenant $script:Tenant -Settings $script:Settings
            Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $type -eq 'POST' }
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like $Logged }
            Should -Invoke Write-StandardsAlert -Times 1 -Exactly
            Should -Invoke Set-CIPPStandardsCompareField -Times 1 -Exactly
        }
    }
}
