# Pester tests for the CIS Microsoft Purview DLP tests (section 3.2)

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    foreach ($Id in '3_2_1', '3_2_2', '3_2_3') {
        . (Join-Path $RepoRoot "Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_$Id.ps1")
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippTestDataFieldManifest.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'

    # Shaped like a cached Get-DlpCompliancePolicy row: unset locations are empty arrays
    function New-DlpPolicy {
        param($Name, $Mode = 'Enable', $Enabled = $true, [hashtable]$Set = @{})
        $Policy = @{
            Name = $Name; Mode = $Mode; Enabled = $Enabled; EnforcementPlanes = $null
            ExchangeLocation = @(); SharePointLocation = @(); OneDriveLocation = @(); TeamsLocation = @(); TeamsLocationException = @()
            LocationInclusions = @(); LocationExclusions = @()
        }
        foreach ($Key in $Set.Keys) { $Policy[$Key] = $Set[$Key] }
        [PSCustomObject]$Policy
    }
    $script:CopilotOnly = @{ EnforcementPlanes = @('CopilotExperiences'); LocationInclusions = @('All') }
}

Describe 'CIS 3.2 DLP tests' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Policies }
    }

    It 'the field manifest hands the tests every field they grade' {
        $Fields = Get-CippTestDataFieldManifest -Type 'DlpCompliancePolicies'
        foreach ($Field in 'Name', 'Mode', 'Enabled', 'ExchangeLocation', 'SharePointLocation', 'OneDriveLocation', 'TeamsLocation', 'TeamsLocationException', 'LocationInclusions', 'LocationExclusions', 'EnforcementPlanes') {
            $Fields | Should -Contain $Field
        }
    }

    It 'CIS_<Id> is skipped without a DLP cache' -ForEach @(@{ Id = '3_2_1' }, @{ Id = '3_2_2' }, @{ Id = '3_2_3' }) {
        $script:Policies = $null

        & "Invoke-CippTestCIS_$Id" -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }

    Context 'Invoke-CippTestCIS_3_2_1' {
        It 'passes on an enforced policy with only <Location> defined, at any scope' -ForEach @(
            @{ Location = 'ExchangeLocation'; Label = 'Exchange' }, @{ Location = 'SharePointLocation'; Label = 'SharePoint' }
            @{ Location = 'OneDriveLocation'; Label = 'OneDrive' }, @{ Location = 'TeamsLocation'; Label = 'Teams' }
        ) {
            $script:Policies = @(New-DlpPolicy -Name 'Scoped' -Set @{ $Location = @('finance@contoso.com') })

            Invoke-CippTestCIS_3_2_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like "*- Scoped ($Label)" }
        }

        It 'counts only the enforced policies that have one of the four locations' {
            $script:Policies = @(
                New-DlpPolicy -Name 'Mail' -Set @{ ExchangeLocation = @('All') }
                New-DlpPolicy -Name 'Files' -Set @{ SharePointLocation = @('All'); OneDriveLocation = @('All') }
                New-DlpPolicy -Name 'Copilot only' -Set $script:CopilotOnly
            )

            Invoke-CippTestCIS_3_2_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '2 of 3*- Mail (Exchange)*- Files (SharePoint, OneDrive)' -and $ResultMarkdown -notlike '*Copilot only*' }
        }

        It 'fails when the only enforced policy covers Copilot alone, and names it' {
            $script:Policies = @(New-DlpPolicy -Name 'Copilot only' -Set $script:CopilotOnly)

            Invoke-CippTestCIS_3_2_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*none has an Exchange*- Copilot only' }
        }

        It 'fails when the policy with a location is in test mode or switched off' {
            $script:Policies = @(
                New-DlpPolicy -Name 'Test' -Mode 'TestWithNotifications' -Set @{ ExchangeLocation = @('All') }
                New-DlpPolicy -Name 'Off' -Enabled $false -Set @{ ExchangeLocation = @('All') }
            )

            Invoke-CippTestCIS_3_2_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like 'No DLP policies are enabled*' }
        }
    }

    Context 'Invoke-CippTestCIS_3_2_2' {
        It 'passes on an enforced policy for all Teams accounts and lists its exceptions' {
            $script:Policies = @(New-DlpPolicy -Name 'Teams' -Set @{ TeamsLocation = @('All'); TeamsLocationException = @('ceo@contoso.com') })

            Invoke-CippTestCIS_3_2_2 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*- Teams (review the exceptions: ceo@contoso.com)' }
        }

        It 'fails a Teams policy that is <Why>' -ForEach @(
            @{ Why = 'scoped to selected accounts'; Mode = 'Enable'; Location = @('Finance') }
            @{ Why = 'in test mode'; Mode = 'TestWithNotifications'; Location = @('All') }
        ) {
            $script:Policies = @(New-DlpPolicy -Name 'Teams' -Mode $Mode -Set @{ TeamsLocation = $Location })

            Invoke-CippTestCIS_3_2_2 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*- Teams (mode $Mode)" }
        }

        It 'fails on an exception list without a Teams location' {
            $script:Policies = @(New-DlpPolicy -Name 'Mail' -Set @{ ExchangeLocation = @('All'); TeamsLocationException = @('ceo@contoso.com') })

            Invoke-CippTestCIS_3_2_2 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like 'No DLP policy covers Microsoft Teams*' }
        }
    }

    Context 'Invoke-CippTestCIS_3_2_3' {
        It 'passes on an enforced Copilot policy for all accounts and lists its exclusions' {
            $script:Policies = @(New-DlpPolicy -Name 'Copilot' -Set ($script:CopilotOnly + @{ LocationExclusions = @('ceo@contoso.com') }))

            Invoke-CippTestCIS_3_2_3 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*- Copilot (review the exclusions: ceo@contoso.com)' }
        }

        It 'fails a Copilot policy that is <Why>' -ForEach @(
            @{ Why = 'scoped to selected accounts'; Mode = 'Enable'; Inclusions = @('Finance') }
            @{ Why = 'in test mode'; Mode = 'TestWithNotifications'; Inclusions = @('All') }
        ) {
            $script:Policies = @(New-DlpPolicy -Name 'Copilot' -Mode $Mode -Set @{ EnforcementPlanes = @('CopilotExperiences'); LocationInclusions = $Inclusions })

            Invoke-CippTestCIS_3_2_3 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*- Copilot (mode $Mode)" }
        }

        It 'fails when no policy is on the Copilot enforcement plane' {
            $script:Policies = @(New-DlpPolicy -Name 'Mail' -Set @{ ExchangeLocation = @('All'); LocationInclusions = @('All') })

            Invoke-CippTestCIS_3_2_3 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like 'No DLP policy covers Microsoft 365 Copilot*' }
        }
    }
}
