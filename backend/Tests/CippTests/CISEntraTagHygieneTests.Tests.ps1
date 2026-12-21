# Pester tests for the CIS Entra tests 5.1.6.3 (guest invitations) and 5.2.2.14 (trusted named locations)

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    foreach ($Id in '5_1_6_3', '5_2_2_14') {
        . (Join-Path $RepoRoot "Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_$Id.ps1")
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippTestDataFieldManifest.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'CIS 5.1.6.3 guest invitations' {
    BeforeEach { Mock Add-CippTestResult { } }

    It '<Value> is <Expected>' -ForEach @(
        @{ Value = 'adminsAndGuestInviters'; Expected = 'Passed' }, @{ Value = 'none'; Expected = 'Passed' }
        @{ Value = 'adminsGuestInvitersAndAllMembers'; Expected = 'Failed' }, @{ Value = 'everyone'; Expected = 'Failed' }
    ) {
        Mock Get-CIPPTestData { [PSCustomObject]@{ allowInvitesFrom = $Value } }

        Invoke-CippTestCIS_5_1_6_3 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
    }
}

Describe 'CIS 5.2.2.14 trusted named locations' {
    BeforeEach {
        Mock Add-CippTestResult { }
        $script:Collected = $true
        Mock Get-CIPPTestData { $script:Locations }
        Mock Get-CIPPDbItem { if ($script:Collected) { [PSCustomObject]@{ DataCount = 0 } } }
    }

    It 'the field manifest hands the test every field it grades' {
        $Fields = Get-CippTestDataFieldManifest -Type 'NamedLocations'
        foreach ($Field in '@odata.type', 'displayName', 'isTrusted', 'ipRanges') { $Fields | Should -Contain $Field }
    }

    It 'is skipped when named locations were never collected' {
        $script:Locations = $null
        $script:Collected = $false

        Invoke-CippTestCIS_5_2_2_14 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }

    It 'passes on a trusted IP location with a range' {
        $script:Locations = @([PSCustomObject]@{ '@odata.type' = '#microsoft.graph.ipNamedLocation'; displayName = 'HQ'; isTrusted = $true; ipRanges = @(@{ cidrAddress = '203.0.113.0/24' }) })

        Invoke-CippTestCIS_5_2_2_14 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*- HQ' }
    }

    It 'fails on <Case>' -ForEach @(
        @{ Case = 'a collected, empty set of named locations'; Locations = @() }
        @{ Case = 'an untrusted IP location'; Locations = @([PSCustomObject]@{ '@odata.type' = '#microsoft.graph.ipNamedLocation'; displayName = 'Guest wifi'; isTrusted = $false; ipRanges = @(@{ cidrAddress = '198.51.100.0/24' }) }) }
        @{ Case = 'a trusted IP location without ranges'; Locations = @([PSCustomObject]@{ '@odata.type' = '#microsoft.graph.ipNamedLocation'; displayName = 'Empty'; isTrusted = $true; ipRanges = @() }) }
        @{ Case = 'a country location only'; Locations = @([PSCustomObject]@{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; displayName = 'Denmark' }) }
    ) {
        $script:Locations = $Locations

        Invoke-CippTestCIS_5_2_2_14 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' }
    }
}
