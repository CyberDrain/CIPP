# Pester tests for Invoke-AddSensitivityLabelPolicyTemplate: capture of a tenant's label policy, and hand-written templates

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:EndpointFile = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel/Invoke-AddSensitivityLabelPolicyTemplate.ps1'
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/SensitivityLabelReads.json') -Raw

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $script:Logs = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = $Sev; tenant = $tenant; message = $message }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Test-CippTemplateWriteAccess { param($Permission, $PartitionKey, $RowKey) $script:WriteAccess }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity {
        [CmdletBinding()]
        param($TableName, $Filter, $Property)
        if ($script:TableReadFails) { Write-Error 'The table could not be read.'; return }
        $script:StoredRows
    }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) $script:Saved.Add($Entity) }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox)
        $script:Calls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams })
        if ($cmdlet -eq 'Get-LabelPolicy') {
            switch ($script:ReadMode) {
                'Throw' { throw 'The request was refused by Microsoft.' }
                'WriteError' { Write-Error 'Failed to get the Compliance URL for contoso.onmicrosoft.com, invalid URL - check the Anchor and try again.'; return }
                default { $script:Policies }
            }
        } elseif ($cmdlet -eq 'Get-Label') {
            $script:Labels
        }
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . $script:EndpointFile

    # The audience fields of a full Get-LabelPolicy row, empty, as Microsoft returns them on an unrestricted policy.
    function Add-AudienceFields($Policy) {
        foreach ($Field in @(
                'ExchangeLocationException', 'ModernGroupLocation', 'ModernGroupLocationException', 'ExchangeAdaptiveScopes',
                'ExchangeAdaptiveScopesException', 'OneDriveAdaptiveScopes', 'OneDriveAdaptiveScopesException', 'OneDriveLocation',
                'OneDriveLocationException', 'PolicyRBACScopes', 'PublicFolderLocation', 'SharePointAdaptiveScopes',
                'SharePointAdaptiveScopesException', 'SharePointLocation', 'SharePointLocationException', 'SkypeLocation',
                'SkypeLocationException', 'TeamsAdaptiveScopes', 'TeamsAdaptiveScopesException')) {
            $Policy | Add-Member -NotePropertyName $Field -NotePropertyValue @() -Force
        }
        $Policy | Add-Member -NotePropertyName 'EndpointDlpAdaptiveScopes' -NotePropertyValue $null -Force
        $Policy | Add-Member -NotePropertyName 'PolicyConstraints' -NotePropertyValue '{"AdministrativeUnit":[]}' -Force
        $Policy | Add-Member -NotePropertyName 'Locations' -NotePropertyValue '' -Force
        $Policy
    }
    function Get-Policy($Name) { foreach ($Policy in $script:Policies) { if ($Policy.Name -eq $Name) { return $Policy } } }
    function Get-Label($DisplayName) { foreach ($Label in $script:Labels) { if ($Label.DisplayName -eq $DisplayName) { return $Label } } }

    $script:GlobalGuid = '348c28ba-81d6-4781-b583-b1b6b4f65277'
    $script:ProbeGuid = '5aaf0c33-bbc5-4b2c-9350-40f624e6888c'
    function Invoke-Add([hashtable]$Body) {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'AddSensitivityLabelPolicyTemplate' }
            Headers = @{}
            Query   = [pscustomobject]@{}
            Body    = [pscustomobject]$Body
        }
        Invoke-AddSensitivityLabelPolicyTemplate -Request $Request -TriggerMetadata $null
    }
    function Invoke-Capture($Guid) { Invoke-Add @{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = $Guid } }
    function Get-SavedTemplate { $script:Saved[0].JSON | ConvertFrom-Json }
}

Describe 'Invoke-AddSensitivityLabelPolicyTemplate' {
    BeforeEach {
        $Reads = $script:Fixture | ConvertFrom-Json
        $script:Labels = $Reads.Labels
        $script:Policies = @(foreach ($Policy in $Reads.Policies) { Add-AudienceFields $Policy })
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:Saved = [System.Collections.Generic.List[object]]::new()
        $script:Logs.Clear()
        $script:StoredRows = @()
        $script:TableReadFails = $false
        $script:ReadMode = 'Ok'
        $script:WriteAccess = $true
    }

    Context 'capture' {
        It 'reads the labels and policies of the named tenant, then stores the policy matched by GUID' {
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 200
            @($script:Calls.cmdlet) | Should -Be @('Get-Label', 'Get-LabelPolicy')
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('contoso.onmicrosoft.com')
            $script:Saved.Count | Should -Be 1
            $script:Saved[0].PartitionKey | Should -Be 'SensitivityLabelPolicyTemplate'
            [guid]::Parse($script:Saved[0].RowKey) | Should -Not -Be ([guid]::Empty)
            (Get-SavedTemplate).Name | Should -Be 'Global sensitivity label policy'
            (Get-SavedTemplate).Comment | Should -Be 'Default sensitivity label policy for all users and groups.'
            @($script:Logs | Where-Object Sev -EQ 'Info').Count | Should -Be 1
            $script:Logs[0].tenant | Should -Be 'contoso.onmicrosoft.com'
        }

        It 'stores labels by display name under their parent, in label priority order, never by id' {
            $null = Invoke-Capture $script:GlobalGuid
            $Stored = @((Get-SavedTemplate).Labels | ForEach-Object { if ($_.ParentDisplayName) { "$($_.ParentDisplayName) / $($_.DisplayName)" } else { $_.DisplayName } })
            $Stored | Should -Be @(
                'Personal', 'Public', 'General / Anyone (unrestricted)', 'General / All Employees (unrestricted)',
                'Confidential / Anyone (unrestricted)', 'Confidential / All Employees', 'Confidential / Trusted People',
                'Highly Confidential / All Employees', 'Highly Confidential / Specified People')
            $script:Saved[0].JSON | Should -Not -Match 'defa4170-'
        }

        It 'leaves out a label group, which Microsoft refuses in a write and publishes by itself with its sublabel, without a note' {
            (Get-Label 'CIPPLp Group').IsLabelGroup = $false
            (Get-Policy 'CIPPLp Probe').Labels | Should -Contain 'CIPPLp Group'
            $Response = Invoke-Capture $script:ProbeGuid
            $Stored = (Get-SavedTemplate).Labels
            @($Stored.DisplayName) | Should -Be @('CIPPLp B', 'CIPPLp Child')
            $Stored[1].ParentDisplayName | Should -Be 'CIPPLp Group'
            $Response.Body.Results | Should -Not -BeLike '*Left out labels*'
        }

        It 'keeps all users for a policy published to all users without restrictions' {
            $Response = Invoke-Capture $script:GlobalGuid
            @((Get-SavedTemplate).ExchangeLocation) | Should -Be @('All')
            $Response.Body.Results | Should -Be "Saved label policy 'Global sensitivity label policy' as a template. Labels: 9. Settings: 8. Audience: all users."
        }

        It 'stores default labels as references to the policy''s own labels and keeps the other settings as read' {
            $null = Invoke-Capture $script:GlobalGuid
            $Settings = (Get-SavedTemplate).AdvancedSettings
            foreach ($Key in 'defaultlabelid', 'outlookdefaultlabel', 'teamworkdefaultlabelid') {
                $Settings.$Key.DisplayName | Should -Be 'All Employees (unrestricted)'
                $Settings.$Key.ParentDisplayName | Should -Be 'General'
            }
            $Settings.mandatory | Should -Be 'false'
            $Settings.disablemandatoryinoutlook | Should -Be 'true'
            $Settings.requiredowngradejustification | Should -Be 'true'
            $Settings.teamworkmandatory | Should -Be 'false'
            $Settings.powerbimandatory | Should -Be 'false'
        }

        It 'leaves out a named audience, says so, and keeps outlook''s None default' {
            $Response = Invoke-Capture $script:ProbeGuid
            $Response.StatusCode | Should -Be 200
            $Template = Get-SavedTemplate
            $Template.PSObject.Properties['ExchangeLocation'] | Should -BeNullOrEmpty
            $Template.AdvancedSettings.defaultlabelid.DisplayName | Should -Be 'CIPPLp B'
            $Template.AdvancedSettings.outlookdefaultlabel | Should -Be 'None'
            $Template.Labels.DisplayName | Should -Contain 'CIPPLp Child'
            $Template.Labels.DisplayName | Should -Not -Contain 'CIPPLp Group'
            ($Template.Labels | Where-Object DisplayName -EQ 'CIPPLp Child').ParentDisplayName | Should -Be 'CIPPLp Group'
            $Response.Body.Results | Should -Be "Saved label policy 'CIPPLp Probe' as a template. Labels: 2. Settings: 2. Audience: left out. Left out the policy's audience (1 user or group). This template can only update an existing policy named 'CIPPLp Probe' and cannot create one. To let it create the policy for all users, add `"ExchangeLocation`": [`"All`"] to the template."
            $script:Saved[0].JSON | Should -Not -Match 'Demo User'
        }

        It 'leaves out the audience of an all-users policy restricted by <Case>, with no hint to publish to all users' -ForEach @(
            @{ Case = 'an exclusion'; Field = 'ExchangeLocationException'; Value = @('Demo User'); Words = 'all users except 1' }
            @{ Case = 'an administrative unit scope'; Field = 'PolicyRBACScopes'; Value = @('11111111-2222-3333-4444-555555555555'); Words = 'administrative units' }
            @{ Case = 'an administrative unit constraint'; Field = 'PolicyConstraints'; Value = '{"AdministrativeUnit":["11111111-2222-3333-4444-555555555555"]}'; Words = 'administrative units' }
            @{ Case = 'an unreadable constraint'; Field = 'PolicyConstraints'; Value = 'not json'; Words = 'administrative units' }
            @{ Case = 'an excluded Microsoft 365 group'; Field = 'ModernGroupLocationException'; Value = @('Sales Team'); Words = 'excluded Microsoft 365 groups' }
            @{ Case = 'an adaptive scope'; Field = 'ExchangeAdaptiveScopes'; Value = @('Finance users'); Words = 'adaptive scopes' }
            @{ Case = 'an adaptive scope exclusion'; Field = 'ExchangeAdaptiveScopesException'; Value = @('Finance users'); Words = 'adaptive scopes' }
            @{ Case = 'a location CIPP does not carry'; Field = 'SharePointLocation'; Value = @('https://contoso.sharepoint.com/sites/finance'); Words = 'locations CIPP does not carry' }
            @{ Case = 'a field Microsoft may add later'; Field = 'CopilotLocation'; Value = @('All'); Words = 'locations CIPP does not carry' }
        ) {
            (Get-Policy 'Global sensitivity label policy') | Add-Member -NotePropertyName $Field -NotePropertyValue $Value -Force
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 200
            (Get-SavedTemplate).PSObject.Properties['ExchangeLocation'] | Should -BeNullOrEmpty
            $Response.Body.Results | Should -BeLike "*Left out the policy's audience ($Words). This template can only update an existing policy named 'Global sensitivity label policy' and cannot create one."
            $Response.Body.Results | Should -Not -BeLike '*"All"*'
        }

        It 'leaves out the audience of an all-users policy that also names Microsoft 365 groups' {
            (Get-Policy 'Global sensitivity label policy').ModernGroupLocation = @('Sales Team')
            $Response = Invoke-Capture $script:GlobalGuid
            (Get-SavedTemplate).PSObject.Properties['ExchangeLocation'] | Should -BeNullOrEmpty
            $Response.Body.Results | Should -BeLike "*Left out the policy's audience (Microsoft 365 groups).*"
        }

        It 'leaves out settings outside the fixed list and names their keys, not their values' {
            $Policy = Get-Policy 'Global sensitivity label policy'
            $Policy.Settings = @($Policy.Settings; '[customurl, https://contoso.example/help?a=1, b=2]')
            $Response = Invoke-Capture $script:GlobalGuid
            (Get-SavedTemplate).AdvancedSettings.PSObject.Properties['customurl'] | Should -BeNullOrEmpty
            $Response.Body.Results | Should -BeLike '*Left out settings CIPP does not carry: customurl.*'
            $Response.Body.Results | Should -Not -BeLike '*contoso.example*'
        }

        It 'never stores a blank setting value (<Shape>)' -ForEach @(
            @{ Shape = 'text'; Setting = '[attachmentaction, ]' }
            @{ Shape = 'key and value'; Setting = [pscustomobject]@{ Key = 'attachmentaction'; Value = ' ' } }
        ) {
            $Policy = Get-Policy 'Global sensitivity label policy'
            $Policy.Settings = @($Policy.Settings; $Setting)
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 200
            (Get-SavedTemplate).AdvancedSettings.PSObject.Properties['attachmentaction'] | Should -BeNullOrEmpty
            $Response.Body.Results | Should -BeLike '*Left out settings with no value: attachmentaction.*'
        }

        It 'reads settings case-insensitively and stores the key in lower case' {
            (Get-Policy 'Confidential-Finance Policy').Settings = @('[AttachmentAction, Automatic]', '[Mandatory, true]')
            $null = Invoke-Capture '2fc11633-f67b-4bda-b2fc-b21357c54023'
            $Stored = (Get-SavedTemplate).AdvancedSettings
            @($Stored.PSObject.Properties.Name) | Should -Be @('attachmentaction', 'mandatory')
            $Stored.attachmentaction | Should -Be 'Automatic'
        }

        It 'refuses the capture when <Key> names <Case>' -ForEach @(
            @{ Key = 'defaultlabelid'; Case = 'a label the policy does not publish'; Value = 'e6a14a1d-1f80-4e73-ab27-dae0da26bdc7'; Reason = 'is not published by this policy' }
            @{ Key = 'outlookdefaultlabel'; Case = 'a label that is not in the tenant'; Value = '99999999-9999-9999-9999-999999999999'; Reason = 'is not a label in contoso.onmicrosoft.com' }
            @{ Key = 'teamworkdefaultlabelid'; Case = 'None, which only outlookdefaultlabel takes'; Value = 'None'; Reason = 'is not a label in contoso.onmicrosoft.com' }
        ) {
            (Get-Policy 'Global sensitivity label policy').Settings = @("[$Key, $Value]")
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike "*its setting $Key names label $Value, which $Reason.*"
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'refuses a default label that is being deleted and leaves out a published label that is being deleted' {
            (Get-Label 'CIPPLp B').Mode = 'PendingDeletion'
            $Response = Invoke-Capture $script:ProbeGuid
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike '*names label 3e3eea6f-7690-4b23-b010-43545e1b59f8, which is being deleted.*'

            (Get-Policy 'CIPPLp Probe').Settings = @('[outlookdefaultlabel, None]')
            $script:Saved.Clear()
            $Response = Invoke-Capture $script:ProbeGuid
            $Response.StatusCode | Should -Be 200
            (Get-SavedTemplate).Labels.DisplayName | Should -Not -Contain 'CIPPLp B'
            $Response.Body.Results | Should -BeLike '*Left out labels that do not exist in contoso.onmicrosoft.com or are being deleted: CIPPLp B.*'
        }

        It 'refuses a policy that is being deleted, as the DLP capture does' {
            (Get-Policy 'Global sensitivity label policy').Mode = 'PendingDeletion'
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -Be "Label policy 'Global sensitivity label policy' is being deleted, so it was not saved as a template."
            $script:Saved.Count | Should -Be 0
        }

        It 'refuses a policy none of whose labels can be saved by name' {
            (Get-Policy 'Confidential-Finance Policy').Labels = @('Retired label')
            $Response = Invoke-Capture '2fc11633-f67b-4bda-b2fc-b21357c54023'
            $Response.StatusCode | Should -Be 400
            $script:Saved.Count | Should -Be 0
        }

        It 'answers 404 after a successful read that does not hold the policy' {
            $Response = Invoke-Capture 'aaaaaaaa-0000-0000-0000-000000000009'
            $Response.StatusCode | Should -Be 404
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 500 and logs an error when the read <ReadMode>' -ForEach @(
            @{ ReadMode = 'Throw' }
            @{ ReadMode = 'WriteError' }
        ) {
            $script:ReadMode = $ReadMode
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results | Should -BeLike 'Failed to save the label policy template:*'
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
        }

        It 'answers 400 without any call when <Case>' -ForEach @(
            @{ Case = 'no tenant is named'; Body = @{ Guid = '348c28ba-81d6-4781-b583-b1b6b4f65277' } }
            @{ Case = 'all tenants are named'; Body = @{ tenantFilter = 'AllTenants'; Guid = '348c28ba-81d6-4781-b583-b1b6b4f65277' } }
            @{ Case = 'no policy GUID is given'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com' } }
            @{ Case = 'the policy GUID is a name'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = 'Global sensitivity label policy' } }
            @{ Case = 'the policy GUID is empty'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = '00000000-0000-0000-0000-000000000000' } }
        ) {
            (Invoke-Add $Body).StatusCode | Should -Be 400
            $script:Calls.Count | Should -Be 0
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 500 without saving when the duplicate check reports a table read error' {
            $ErrorActionPreference = 'Continue'
            $script:TableReadFails = $true
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 500
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
        }

        It 'warns, without refusing, when another template already describes the policy' {
            $script:StoredRows = @(
                [pscustomobject]@{ PartitionKey = 'SensitivityLabelPolicyTemplate'; RowKey = '1'; JSON = '{"Name":"Other policy","Labels":[{"DisplayName":"Public"}]}' }
                [pscustomobject]@{ PartitionKey = 'SensitivityLabelPolicyTemplate'; RowKey = '2'; JSON = '{"Name":"Global sensitivity label policy","Labels":[{"DisplayName":"Public"}]}' }
            )
            $Response = Invoke-Capture $script:GlobalGuid
            $Response.StatusCode | Should -Be 200
            $script:Saved.Count | Should -Be 1
            $Response.Body.Results | Should -BeLike "*Another saved template already describes label policy 'Global sensitivity label policy'.*"
        }

        It 'answers 403 without any call when the role cannot create shared templates' {
            $script:WriteAccess = $false
            (Invoke-Capture $script:GlobalGuid).StatusCode | Should -Be 403
            $script:Calls.Count | Should -Be 0
            $script:Saved.Count | Should -Be 0
        }

        It 'is not an AnyTenant endpoint, so the dispatcher checks the captured tenant against the caller''s tenants' {
            $Functionality = ([System.Management.Automation.Language.Parser]::ParseFile($script:EndpointFile, [ref]$null, [ref]$null)).FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)[0].GetHelpContent().Functionality
            $Functionality.Trim() | Should -Be 'Entrypoint'
        }
    }

    Context 'hand-written template' {
        It 'stores the template without reading any tenant and logs it globally' {
            $Json = '{"Name":"UMB Labels - v1.0","Labels":[{"DisplayName":"Internal"},{"DisplayName":"All Employees","ParentDisplayName":"Confidential"}],"ExchangeLocation":["All"],"AdvancedSettings":{"defaultlabelid":{"DisplayName":"Internal"},"mandatory":"true"}}'
            $Response = Invoke-Add @{ PowerShellCommand = $Json; tenantFilter = 'contoso.onmicrosoft.com' }
            $Response.StatusCode | Should -Be 200
            $script:Calls.Count | Should -Be 0
            $Saved = Get-SavedTemplate
            $Saved.Name | Should -Be 'UMB Labels - v1.0'
            $Saved.Labels[1].ParentDisplayName | Should -Be 'Confidential'
            $Saved.AdvancedSettings.defaultlabelid.DisplayName | Should -Be 'Internal'
            $script:Logs[0].tenant | Should -Be 'Global'
        }

        It 'answers 400 and stores nothing when <Case>' -ForEach @(
            @{ Case = 'it is not JSON'; Json = '{"Name":'; Words = 'not valid JSON' }
            @{ Case = 'it has no Name'; Json = '{"Labels":[{"DisplayName":"Internal"}]}'; Words = 'needs the Name' }
            @{ Case = 'it has no labels'; Json = '{"Name":"P","Labels":[]}'; Words = 'at least one label' }
            @{ Case = 'a setting is blank'; Json = '{"Name":"P","Labels":[{"DisplayName":"Internal"}],"AdvancedSettings":{"mandatory":" ","attachmentaction":null}}'; Words = 'These settings have no value: mandatory, attachmentaction.*' }
        ) {
            $Response = Invoke-Add @{ PowerShellCommand = $Json }
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike "*$Words*"
            $script:Saved.Count | Should -Be 0
        }
    }
}
