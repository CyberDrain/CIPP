BeforeAll {
    $Public = "$PSScriptRoot/../../Modules/CIPPCore/Public"
    foreach ($Name in 'Get-CIPPTextReplacement', 'Resolve-CIPPAppleProfilePayload', 'TenantGroups/Merge-CIPPListVariableValue',
        'Test-CIPPIntuneTemplate', 'Get-CIPPIntuneTemplateType', 'Get-CIPPIntuneDeployableType', 'Get-CIPPIntunePolicyName',
        'Test-CIPPIntuneSchemaPayload', 'Set-CIPPIntunePolicy') {
        . "$Public/$Name.ps1"
    }
    function Get-Tenants { param($TenantFilter) @{ customerId = $TenantFilter; displayName = 'Å & <B> $1' } }
    function Get-CIPPTable { param($TableName) @{} }
    function Get-CIPPTenantGroupVariables { param($CustomerId) @{} }
    function Get-CIPPAzDataTableEntity {
        param($Filter)
        foreach ($Id in 'a', 'b') {
            if ($Filter.Contains("PartitionKey eq '$Id'")) {
                [pscustomobject]@{ PartitionKey = $Id; RowKey = 'UniFiOrgDomain'; Value = "$Id.ui.com" }
            }
        }
    }
    function New-GraphGetRequest { param($Uri, $TenantId) @() }
    function Find-CIPPFuzzyPolicyMatch { param($DisplayName, $ExistingPolicies, $MaxDistance, $ODataType) }
    function Write-LogMessage { param($Message, $Tenant, $API, $Headers, $Sev) }
    function New-GraphPOSTRequest {
        param($Uri, $TenantId, $Type, $Body, $ApprovalAssignParams)
        $script:PostedBody = $Body
        [pscustomobject]@{ id = 'test-policy' }
    }
    function New-ApplePolicy {
        param($Xml, $Type = 'macOSCustomAppConfiguration')
        $Field = if ($Type -eq 'macOSCustomAppConfiguration') { 'configurationXml' } else { 'payload' }
        @{ '@odata.type' = "#microsoft.graph.$Type"; displayName = 'Example'; $Field = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Xml)) } | ConvertTo-Json
    }
    function Read-AppleXml {
        param($Json)
        $Object = $Json | ConvertFrom-Json
        [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($Object.configurationXml ?? $Object.payload)))
    }
    function Invoke-Render {
        param($Json, $Tenant = 'a')
        Get-CIPPTextReplacement -Text $Json -TenantFilter $Tenant -IntunePolicy -EscapeForJson
    }
}

Describe 'Apple XML in Intune templates' {
    It 'renders isolated UniFi values and is stable on a second pass' {
        $Template = New-ApplePolicy '<key>OrgDomain</key><string>%UniFiOrgDomain%</string>'
        $First = Invoke-Render $Template
        Read-AppleXml $First | Should -BeExactly '<key>OrgDomain</key><string>a.ui.com</string>'
        Read-AppleXml (Invoke-Render $Template b) | Should -Match 'b.ui.com'
        Invoke-Render $First | Should -BeExactly $First
        Read-AppleXml $Template | Should -Match '%UniFiOrgDomain%'
    }
    It 'processes strings in <Type> and preserves keys, data, and Apple placeholders' -ForEach @(
        @{ Type = 'macOSCustomConfiguration' }, @{ Type = 'iosCustomConfiguration' }, @{ Type = 'macOSCustomAppConfiguration' }
    ) {
        $Template = New-ApplePolicy '<?xml version="1.0"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist><dict><key>%tenantid%</key><string>%tenantname%/%tenantid%/%short_name%</string><key>Blob</key><data>AA==</data></dict></plist>' $Type
        $Xml = Read-AppleXml (Invoke-Render $Template)
        $Xml | Should -Match 'Å &amp; &lt;B&gt; \$1/a/%short_name%'
        $Xml | Should -Match '<key>%tenantid%</key>'
        $Xml | Should -Match '<data>AA==</data>'
    }
    It 'posts a resolved preference through the actual device policy writer' {
        $Json = New-ApplePolicy '<dict><key>OrgDomain</key><string>%UniFiOrgDomain%</string></dict>'
        Set-CIPPIntunePolicy -TemplateType Device -DisplayName Example -RawJSON $Json -TenantFilter b | Should -BeLike 'Successfully added policy*'
        Read-AppleXml $script:PostedBody | Should -BeExactly '<dict><key>OrgDomain</key><string>b.ui.com</string></dict>'
    }
    It 'preserves percent-encoded UTF-8 and resolves the outer name too' {
        $Json = (New-ApplePolicy '<dict><string>https://%UniFiOrgDomain%/%C3%A5</string></dict>').Replace('Example', '%tenantid%')
        $Rendered = Invoke-Render $Json
        Read-AppleXml $Rendered | Should -Match 'https://a.ui.com/%C3%A5'
        ($Rendered | ConvertFrom-Json).displayName | Should -BeExactly 'a'
    }
    It 'rejects invalid Base64 for a supported Apple type' {
        { Invoke-Render '{"@odata.type":"#microsoft.graph.iosCustomConfiguration","payload":"!"}' } | Should -Throw -ExpectedMessage 'Invalid Base64*'
    }
    It 'leaves ordinary Graph bodies untouched' {
        $Json = New-ApplePolicy '<dict><string>%tenantid%</string></dict>'
        Get-CIPPTextReplacement -Text $Json -TenantFilter a -EscapeForJson | Should -BeExactly $Json
    }
    It 'passes through <Example> byte for byte' -ForEach @(
        @{ Example = 'bplist00%tenantid%' }, @{ Example = '0opaqueCMS%tenantid%' },
        @{ Example = '<dict><string>%short_name%</string></dict>' }, @{ Example = '<dict><string>fixed</string></dict>' }
    ) {
        $Json = New-ApplePolicy $Example
        Invoke-Render $Json | Should -BeExactly $Json
    }
    It 'rejects malformed or unsafe XML without revealing its contents' -ForEach @(
        @{ Xml = '<dict>private%tenantid%' },
        @{ Xml = '<!DOCTYPE plist [<!ENTITY x "private">]><plist><string>&x;%tenantid%</string></plist>' }
    ) {
        { Invoke-Render (New-ApplePolicy $Xml) } | Should -Throw -ExpectedMessage 'Invalid Apple XML template*'
    }
    It 'reports a missing variable in validation and refuses a deployment before contacting Graph' {
        $Json = New-ApplePolicy '<dict><string>%MissingSetting%</string></dict>'
        $Validation = Test-CIPPIntuneTemplate -RawJSON $Json -TemplateType Device -DisplayName Example -TenantFilter a
        $Validation.Findings.Code | Should -Contain 'AppleProfileReplacementFailed'
        { Set-CIPPIntunePolicy -RawJSON $Json -TemplateType Device -TenantFilter a } | Should -Throw -ExpectedMessage '*%MissingSetting%*'
    }
}
