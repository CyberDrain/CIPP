# The CIS section 1 tests that graded something other than the v7 audit asks for.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CippDbRole { [CmdletBinding()] param($TenantFilter, [switch]$IncludePrivilegedRoles) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    foreach ($Id in '1_1_1', '1_3_7', '1_3_9') {
        . (Join-Path $RepoRoot "Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_$Id.ps1")
    }
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'CIS section 1 tests' {
    Context 'cloud-only administrative accounts (1.1.1)' {
        BeforeEach {
            Mock Add-CippTestResult { }
            Mock Get-CippDbRole { [PSCustomObject]@{ roleTemplateId = 'role-ga'; members = @([PSCustomObject]@{ id = 'admin-1' }) } }
            Mock Get-CIPPTestData { } -ParameterFilter { $Type -eq 'RoleAssignmentScheduleInstances' }
            Mock Get-CIPPTestData { $script:Users } -ParameterFilter { $Type -eq 'Users' }
        }

        It 'passes a licensed cloud-only admin on an onmicrosoft.com UPN' {
            $script:Users = @([PSCustomObject]@{ id = 'admin-1'; userPrincipalName = 'adm@contoso.onmicrosoft.com'; onPremisesSyncEnabled = $null; assignedLicenses = @([PSCustomObject]@{ skuId = 'sku-1' }) })

            Invoke-CippTestCIS_1_1_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
        }

        It 'fails a synced admin' {
            $script:Users = @([PSCustomObject]@{ id = 'admin-1'; userPrincipalName = 'adm@contoso.onmicrosoft.com'; onPremisesSyncEnabled = $true; assignedLicenses = @() })

            Invoke-CippTestCIS_1_1_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*adm@contoso.onmicrosoft.com | True | True |*' }
        }

        It 'fails an admin on <Upn>' -ForEach @(
            @{ Upn = 'adm@contoso.com' }
            @{ Upn = 'adm@notonmicrosoft.com' }
        ) {
            $script:Users = @([PSCustomObject]@{ id = 'admin-1'; userPrincipalName = $Upn; onPremisesSyncEnabled = $null; assignedLicenses = @() })

            Invoke-CippTestCIS_1_1_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*$Upn | False | False |*" }
        }
    }

    Context 'third-party storage in Microsoft 365 on the web (1.3.7)' {
        BeforeEach {
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { $script:ServicePrincipals } -ParameterFilter { $Type -eq 'ServicePrincipals' }
        }

        It 'is <Expected> when the Microsoft 365 on the web principal is <Case>' -ForEach @(
            @{ Case = 'missing'; Expected = 'Failed'; Principal = [PSCustomObject]@{ appId = '00000003-0000-0000-c000-000000000000'; accountEnabled = $true } }
            @{ Case = 'enabled'; Expected = 'Failed'; Principal = [PSCustomObject]@{ appId = 'c1f33bc0-bdb4-4248-ba9b-096807ddb43e'; accountEnabled = $true } }
            @{ Case = 'disabled'; Expected = 'Passed'; Principal = [PSCustomObject]@{ appId = 'c1f33bc0-bdb4-4248-ba9b-096807ddb43e'; accountEnabled = $false } }
        ) {
            $script:ServicePrincipals = @($Principal)

            Invoke-CippTestCIS_1_3_7 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
        }
    }

    Context 'shared Bookings pages (1.3.9)' {
        BeforeEach {
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { [PSCustomObject]@{ BookingsEnabled = $script:BookingsEnabled } } -ParameterFilter { $Type -eq 'ExoOrganizationConfig' }
            Mock Get-CIPPTestData { $script:Owa } -ParameterFilter { $Type -eq 'OwaMailboxPolicy' }
        }

        It 'passes when Bookings is off organisation-wide, without reading the OWA policy' {
            $script:BookingsEnabled = $false
            $script:Owa = $null

            Invoke-CippTestCIS_1_3_9 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
            Should -Invoke Get-CIPPTestData -Times 0 -Exactly -ParameterFilter { $Type -eq 'OwaMailboxPolicy' }
        }

        It 'is <Expected> when Bookings is on and the policy marked default has creation set to <Creation>' -ForEach @(
            @{ Creation = $false; Expected = 'Passed' }
            @{ Creation = $true; Expected = 'Failed' }
        ) {
            $script:BookingsEnabled = $true
            $script:Owa = @(
                [PSCustomObject]@{ Identity = 'OwaMailboxPolicy-Default'; IsDefault = $false; BookingsMailboxCreationEnabled = -not $Creation }
                [PSCustomObject]@{ Identity = 'Company'; IsDefault = $true; BookingsMailboxCreationEnabled = $Creation }
            )

            Invoke-CippTestCIS_1_3_9 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected -and $ResultMarkdown -like "*'Company'*" }
        }

        It 'is skipped when <Case>' -ForEach @(
            @{ Case = 'no policy is the default'; Policy = [PSCustomObject]@{ Identity = 'Kiosk'; IsDefault = $false; BookingsMailboxCreationEnabled = $false } }
            @{ Case = 'the default policy has no creation setting'; Policy = [PSCustomObject]@{ Identity = 'OwaMailboxPolicy-Default'; IsDefault = $true } }
        ) {
            $script:BookingsEnabled = $true
            $script:Owa = @($Policy)

            Invoke-CippTestCIS_1_3_9 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
        }

        It 'is skipped when Bookings is on and the OWA policy was never collected' {
            $script:BookingsEnabled = $true
            $script:Owa = $null

            Invoke-CippTestCIS_1_3_9 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
        }
    }
}
