# Pester tests for Invoke-CippTestCIS_5_1_8_1 (password hash sync, graded on the Secure Score
# control) and Invoke-CippTestCIS_7_2_8 (external sharing restricted by security group).

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type, $Fields, $Id) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Helpers/ConvertTo-CippMarkdownCell.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_5_1_8_1.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_7_2_8.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'

    function New-Score {
        param([string]$Created, $On)
        [PSCustomObject]@{
            createdDateTime = $Created
            controlScores   = @(
                [PSCustomObject]@{ controlName = 'AdminMFAV2'; on = 'true' }
                if ($null -ne $On) { [PSCustomObject]@{ controlName = 'PasswordHashSync'; on = $On; lastSynced = '2026-12-17T06:36:59Z' } }
            )
        }
    }
}

Describe 'Invoke-CippTestCIS_5_1_8_1' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Org } -ParameterFilter { $Type -eq 'Organization' }
        Mock Get-CIPPTestData { $script:Scores } -ParameterFilter { $Type -eq 'SecureScore' }
        Mock Get-CIPPTestData { $script:Domains } -ParameterFilter { $Type -eq 'Domains' }
        $script:Org = [PSCustomObject]@{ onPremisesSyncEnabled = $true }
        $script:Domains = @([PSCustomObject]@{ id = 'contoso.com'; authenticationType = 'Managed' })
    }

    It 'passes a cloud-only tenant without reading Secure Score' {
        $script:Org = [PSCustomObject]@{ onPremisesSyncEnabled = $null }
        Invoke-CippTestCIS_5_1_8_1 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*cloud-only*' }
        Should -Invoke Get-CIPPTestData -Times 0 -Exactly -ParameterFilter { $Type -eq 'SecureScore' }
    }

    It 'passes a hybrid tenant whose control is on' {
        $script:Scores = @(New-Score -Created '2026-12-19T00:00:00Z' -On 'true')
        Invoke-CippTestCIS_5_1_8_1 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*2026-12-17*' }
    }

    It 'grades the newest snapshot' {
        $script:Scores = @(
            New-Score -Created '2026-12-18T00:00:00Z' -On 'true'
            New-Score -Created '2026-12-19T00:00:00Z' -On 'false'
            New-Score -Created '2026-12-17T00:00:00Z' -On 'true'
        )
        Invoke-CippTestCIS_5_1_8_1 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*not enabled*' }
    }

    It 'fails a hybrid tenant whose control is off' {
        $script:Scores = @(New-Score -Created '2026-12-19T00:00:00Z' -On 'false')
        Invoke-CippTestCIS_5_1_8_1 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*not enabled*' }
    }

    It 'skips and lists the domains when the control is off and a domain is federated' {
        $script:Scores = @(New-Score -Created '2026-12-19T00:00:00Z' -On 'false')
        $script:Domains = @(
            [PSCustomObject]@{ id = 'contoso.com'; authenticationType = 'Managed' }
            [PSCustomObject]@{ id = 'fed.contoso.com'; authenticationType = 'Federated' }
        )
        Invoke-CippTestCIS_5_1_8_1 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like '*fed.contoso.com*' -and $ResultMarkdown -notlike '*: contoso.com*' }
    }

    It 'is skipped when Secure Score has no <Case>' -ForEach @(
        @{ Case = 'snapshot'; Scores = $null }
        @{ Case = 'PasswordHashSync control'; Scores = 'NoControl' }
    ) {
        $script:Scores = if ($Scores) { @(New-Score -Created '2026-12-19T00:00:00Z') } else { $null }
        Invoke-CippTestCIS_5_1_8_1 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like '*Get-ADSyncAADCompanyFeature*' }
    }

    It 'is skipped when the Organization cache is empty' {
        $script:Org = $null
        Invoke-CippTestCIS_5_1_8_1 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like 'Organization cache*' }
    }
}

Describe 'Invoke-CippTestCIS_7_2_8' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:SPO } -ParameterFilter { $Type -eq 'SPOTenant' }
        Mock Get-CIPPTestData { $script:Groups } -ParameterFilter { $Type -eq 'Groups' }
        $script:Groups = @([PSCustomObject]@{ id = '11111111-1111-1111-1111-111111111111'; displayName = 'External | Sharers' })
    }

    It 'passes when external sharing is disabled' {
        $script:SPO = [PSCustomObject]@{ SharingCapability = 0; GuestSharingGroupAllowListInTenantByGroupId = @(); WhoCanShareAllowListInTenantByGroupId = @() }
        Invoke-CippTestCIS_7_2_8 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*disabled*' }
    }

    It 'fails when sharing is on and both lists are empty' {
        $script:SPO = [PSCustomObject]@{ SharingCapability = 2; GuestSharingGroupAllowListInTenantByGroupId = @(); WhoCanShareAllowListInTenantByGroupId = $null }
        Invoke-CippTestCIS_7_2_8 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like 'Any user can share externally*' }
        Should -Invoke Get-CIPPTestData -Times 0 -Exactly -ParameterFilter { $Type -eq 'Groups' }
    }

    It 'passes and names the group in the authenticated guest list' {
        $script:SPO = [PSCustomObject]@{ SharingCapability = 1; GuestSharingGroupAllowListInTenantByGroupId = @('11111111-1111-1111-1111-111111111111'); WhoCanShareAllowListInTenantByGroupId = @() }
        Invoke-CippTestCIS_7_2_8 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*External \| Sharers | Authenticated guests only*' }
    }

    It 'passes on the Anyone list alone and shows the id of a group it cannot name' {
        $script:SPO = [PSCustomObject]@{ SharingCapability = 2; GuestSharingGroupAllowListInTenantByGroupId = @(); WhoCanShareAllowListInTenantByGroupId = @('/Guid(22222222-2222-2222-2222-222222222222)/') }
        Invoke-CippTestCIS_7_2_8 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*| 22222222-2222-2222-2222-222222222222 | Anyone links*' }
        Should -Invoke Get-CIPPTestData -Times 1 -Exactly -ParameterFilter { $Type -eq 'Groups' -and $Id -contains '22222222-2222-2222-2222-222222222222' }
    }

    It 'is skipped when the SPOTenant cache is empty' {
        $script:SPO = $null
        Invoke-CippTestCIS_7_2_8 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}
