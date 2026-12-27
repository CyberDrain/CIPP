BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function New-GraphGetRequest { param($uri, $tenantid, $noPagination) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Get-CIPPIntuneDefinitionIndex { }
    foreach ($Name in 'New-CIPPCatalogSettingInstance', 'ConvertFrom-CIPPGroupPolicyMigrationReport', 'Get-CippErrorStatusCode', 'Invoke-ExecGPOImport') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" -File | Select-Object -First 1 -ExpandProperty FullName)
    }

    $script:Fixtures = Join-Path $RepoRoot 'Tests/Fixtures/GPOMigration'
    $script:Definitions = @{}
    foreach ($Def in (Get-Content (Join-Path $script:Fixtures 'definitions.json') -Raw | ConvertFrom-Json)) { $script:Definitions[$Def.id] = $Def }

    function Get-Report($Name) { Get-Content (Join-Path $script:Fixtures "report-$Name.json") -Raw | ConvertFrom-Json }
    # Every setting as "<parent path>/<definition id>=<value>", the shape the portal's policies were captured in.
    function Get-FlatSetting($Policy) {
        $Out = [System.Collections.Generic.List[string]]::new()
        $Stack = [System.Collections.Generic.Stack[object]]::new()
        foreach ($Setting in $Policy.settings) { $Stack.Push(@('', $Setting.settingInstance)) }
        while ($Stack.Count) {
            $Path, $Instance = $Stack.Pop()
            $Key = "$Path/$($Instance.settingDefinitionId)"
            $Value = if ($Instance.simpleSettingCollectionValue) { $Instance.simpleSettingCollectionValue.value -join ',' }
            elseif ($Instance.groupSettingCollectionValue) { "$(@($Instance.groupSettingCollectionValue).Count) entries" }
            else { ($Instance.choiceSettingValue ?? $Instance.simpleSettingValue).value }
            $Out.Add("$Key=$Value")
            foreach ($Child in @($Instance.choiceSettingValue.children) + @($Instance.groupSettingCollectionValue.children)) { if ($Child) { $Stack.Push(@($Key, $Child)) } }
        }
        @($Out | Sort-Object)
    }
}

Describe 'ConvertFrom-CIPPGroupPolicyMigrationReport' {
    BeforeEach {
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) {
                $Id = [regex]::Match($Request.url, "configurationSettings\('(.+)'\)").Groups[1].Value
                if ($script:Definitions[$Id]) { [pscustomobject]@{ id = $Request.id; status = 200; body = $script:Definitions[$Id] } }
                else { [pscustomobject]@{ id = $Request.id; status = 404; body = $null } }
            }
        }
    }

    It 'builds the same policy as the Intune portal for <Name>' -ForEach @(@{ Name = 'sample-gpo' }, @{ Name = 'inversion-gpo' }) {
        $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report $Name) -TenantFilter 'contoso.onmicrosoft.com'
        $Expected = @(Get-Content (Join-Path $script:Fixtures "expected-$Name.json") -Raw | ConvertFrom-Json | Sort-Object)
        Get-FlatSetting ($Result.policy | ConvertTo-Json -Depth 30 | ConvertFrom-Json) | Should -Be $Expected
    }

    It 'reports what Intune has no equivalent for' {
        $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report 'sample-gpo') -TenantFilter 'contoso.onmicrosoft.com'
        $Result.migrated.Count | Should -Be 8
        $Result.notMigrated.setting | Should -Be 'DriveMapSettings/Drive(1)'
        $Result.notMigrated.reason | Should -Be 'Intune has no equivalent for this Group Policy setting.'
    }

    Context 'a GPO the Intune portal cannot migrate' {
        BeforeAll {
            Mock New-GraphBulkRequest {
                foreach ($Request in $Requests) {
                    $Id = [regex]::Match($Request.url, "configurationSettings\('(.+)'\)").Groups[1].Value
                    [pscustomobject]@{ id = $Request.id; status = 200; body = $script:Definitions[$Id] }
                }
            }
            $script:Allow = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report 'allow-gpo') -TenantFilter 'contoso.onmicrosoft.com'
            $script:AllowFlat = Get-FlatSetting ($script:Allow.policy | ConvertTo-Json -Depth 30 | ConvertFrom-Json)
        }

        It 'reverses an Allow setting a "Turn off" policy maps to' {
            $script:AllowFlat | Should -Contain '/user_vendor_msft_policy_config_experience_allowwindowsspotlight=user_vendor_msft_policy_config_experience_allowwindowsspotlight_0'
        }

        It 'finds the setting from the MDM URI when Graph leaves the id empty' {
            $script:AllowFlat | Should -Contain '/device_vendor_msft_policy_config_system_allowlocation=device_vendor_msft_policy_config_system_allowlocation_0'
        }

        It 'adds required child settings the export left out, with their defaults' {
            $Default = $script:Definitions['device_vendor_msft_policy_config_admx_settingsync_disablesettingsync_checkbox_useroverride'].defaultOptionId
            $script:AllowFlat | Should -Contain "/device_vendor_msft_policy_config_admx_settingsync_disablesettingsync/device_vendor_msft_policy_config_admx_settingsync_disablesettingsync_checkbox_useroverride=$Default"
        }

        It 'leaves out a setting that only applies under a value the GPO turns off, and says why' {
            $script:AllowFlat -like '*allowthirdpartysuggestionsinwindowsspotlight*' | Should -BeNullOrEmpty
            $Row = $script:Allow.notMigrated.Where({ $_.setting -like 'Do not suggest third-party*' })
            $Row.reason | Should -BeLike "Only applies when 'Allow Windows Spotlight*' allows it, and this GPO turns that off."
        }
    }

    It 'keeps the first of two GPO settings that map to the same Intune setting' {
        $Report = Get-Report 'sample-gpo'
        $Copy = $Report.groupPolicySettingMappings.Where({ $_.settingName -eq 'Prevent enabling lock screen camera' })[0] | Select-Object *
        $Copy.id = 'duplicate'
        $Report.groupPolicySettingMappings = @($Report.groupPolicySettingMappings) + $Copy
        $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report $Report -TenantFilter 'contoso.onmicrosoft.com'
        @((Get-FlatSetting ($Result.policy | ConvertTo-Json -Depth 30 | ConvertFrom-Json)) -like '*preventenablinglockscreencamera*').Count | Should -Be 1
        $Result.notMigrated.reason | Should -Contain 'Another setting in this GPO sets the same Intune setting.'
    }

    Context 'lists, groups and catalog corrections' {
        BeforeAll {
            Mock New-GraphBulkRequest {
                foreach ($Request in $Requests) {
                    $Id = [regex]::Match($Request.url, "configurationSettings\('(.+)'\)").Groups[1].Value
                    if ($script:Definitions[$Id]) { [pscustomobject]@{ id = $Request.id; status = 200; body = $script:Definitions[$Id] } }
                    else { [pscustomobject]@{ id = $Request.id; status = 404; body = $null } }
                }
            }
            # The real catalog also holds the Edge settings Group Policy analytics maps Chrome policies to.
            Mock Get-CIPPIntuneDefinitionIndex {
                $Index = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($Id in $script:Definitions.Keys) { $Index[$Id] = @{} }
                foreach ($Mapping in (Get-Report 'list-gpo').groupPolicySettingMappings) { if ($Mapping.intuneSettingDefinitionId) { $Index[$Mapping.intuneSettingDefinitionId] = @{} } }
                foreach ($Id in $script:ExtraCatalogIds) { $Index[$Id] = @{} }
                $Index
            }
            $script:ExtraCatalogIds = @()
            $script:UserRights = @{ SeDenyInteractiveLogonRight = @('*S-1-5-32-546', '*S-1-5-21-1121370859-3266386150-3754134027-1105') }
            $script:List = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report 'list-gpo') -TenantFilter 'contoso.onmicrosoft.com' -GpoSettings @{ UserRights = $script:UserRights }
            $script:ListFlat = Get-FlatSetting ($script:List.policy | ConvertTo-Json -Depth 30 | ConvertFrom-Json)
        }

        It 'sends user rights as the SIDs from the GPO and flags domain accounts' {
            $script:ListFlat | Should -Contain '/device_vendor_msft_policy_config_userrights_denylocallogon=*S-1-5-32-546,*S-1-5-21-1121370859-3266386150-3754134027-1105'
            $script:List.migrated.Where({ $_.setting -eq 'SeDenyInteractiveLogonRight' }).note | Should -BeLike '*hybrid-joined*'
        }

        It 'falls back to the account names the report gives' {
            $script:ListFlat | Should -Contain '/device_vendor_msft_policy_config_userrights_actaspartoftheoperatingsystem=LAB\group2'
        }

        It 'builds a key and value list as one entry per row' {
            $Asr = '/device_vendor_msft_policy_config_admx_microsoftdefenderantivirus_exploitguard_asr_rules/device_vendor_msft_policy_config_admx_microsoftdefenderantivirus_exploitguard_asr_rules_exploitguard_asr_rules'
            $Rows = @((Get-Report 'list-gpo').groupPolicySettingMappings.Where({ $_.settingName -like '*Set the state for each ASR rule*' })[0].settingValue | ConvertFrom-Json)
            $script:ListFlat | Should -Contain "$Asr=$($Rows.Count) entries"
            $script:ListFlat | Should -Contain "$Asr/device_vendor_msft_policy_config_admx_microsoftdefenderantivirus_exploitguard_asr_rules_exploitguard_asr_rules_key=$($Rows[0].Name)"
        }

        It 'keeps a single-row key and value list as one entry' {
            $Report = Get-Report 'list-gpo'
            $Asr = $Report.groupPolicySettingMappings.Where({ $_.settingName -like '*Set the state for each ASR rule*' })[0]
            $Asr.settingValue = '[{"Name":"BE9BA2D9-53EA-4CDC-84E5-9B1EEEE46550","Data":"1"}]'
            $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report $Report -TenantFilter 'contoso.onmicrosoft.com'
            $Flat = Get-FlatSetting ($Result.policy | ConvertTo-Json -Depth 30 | ConvertFrom-Json)
            @($Flat -like '*exploitguard_asr_rules_exploitguard_asr_rules=1 entries').Count | Should -Be 1
            @($Flat -like '*exploitguard_asr_rules_value=1').Count | Should -Be 1
        }

        It 'migrates supported settings whose Group Policy parent has no Intune equivalent' {
            $script:ListFlat | Should -Contain '/device_vendor_msft_policy_config_defender_cloudblocklevel=device_vendor_msft_policy_config_defender_cloudblocklevel_2'
            $script:List.notMigrated.reason | Should -Not -Contain 'Part of a setting that was not migrated.'
        }

        It 'nests settings under a group parent and matches keyed options' {
            $script:ListFlat | Should -Contain '/device_vendor_msft_policy_config_defender_threatseveritydefaultaction=1 entries'
            $script:ListFlat | Should -Contain '/device_vendor_msft_policy_config_defender_threatseveritydefaultaction/device_vendor_msft_policy_config_defender_threatseveritydefaultaction_severethreats=device_vendor_msft_policy_config_defender_threatseveritydefaultaction_severethreats_quarantine'
        }

        It 'moves Chrome settings that Intune matched to Edge back to Chrome, matching options by their text' {
            $script:ListFlat -like '*microsoft_edge*' | Should -BeNullOrEmpty
            $script:ListFlat -like '/device_vendor_msft_policy_config_chromeintunev1~policy~googlechrome_downloadrestrictions/*downloadrestrictions_downloadrestrictions=*' | Should -Not -BeNullOrEmpty
            $script:ListFlat -like '*googlechrome~extensions_extensioninstallblocklist_extensioninstallblocklistdesc=`*' | Should -Not -BeNullOrEmpty
        }

        It 'reports a Chrome setting with no Chrome equivalent instead of configuring Edge' {
            $Report = Get-Report 'list-gpo'
            $Mapping = $Report.groupPolicySettingMappings.Where({ $_.settingName -eq 'Allow download restrictions/Download restrictions' })[0]
            $Mapping.mdmSettingUri = $Mapping.mdmSettingUri -replace 'DownloadRestrictions_DownloadRestrictions$', 'NoSuchPolicy'
            $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report $Report -TenantFilter 'contoso.onmicrosoft.com'
            $Result.notMigrated.Where({ $_.setting -eq 'Allow download restrictions/Download restrictions' }).reason | Should -Be 'Intune matched this Chrome setting to Microsoft Edge and has no single Chrome setting for it.'
        }

        It 'does not guess between two Chrome settings that match equally well' {
            $script:ExtraCatalogIds = @('device_vendor_msft_policy_config_chromeintunev141~policy~googlechrome_downloadrestrictions')
            try {
                $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report 'list-gpo') -TenantFilter 'contoso.onmicrosoft.com'
            } finally { $script:ExtraCatalogIds = @() }
            $Result.notMigrated.Where({ $_.setting -eq 'Allow download restrictions' }).reason | Should -Be 'Intune matched this Chrome setting to Microsoft Edge and has no single Chrome setting for it.'
        }

        It 'finds an Office setting whose ADMX category was renamed' {
            $script:ListFlat -like '/user_vendor_msft_policy_config_ppt16v2~policy~l_ppt~*l_powerpoint972003presentationsshowstemplatesandaddinfiles=*' | Should -Not -BeNullOrEmpty
        }

        It 'produces a policy every row of which is accounted for' {
            $script:List.migrated.Count + $script:List.notMigrated.Count | Should -Be (Get-Report 'list-gpo').groupPolicySettingMappings.Count
            $script:List.notMigrated.setting | Should -Be @('SeDenyBatchLogonRight', 'Select cloud protection level', 'Specify threat alert levels at which default action should not be taken when detected')
        }
    }

    Context 'security policy and Windows baseline shapes' {
        BeforeAll {
            Mock New-GraphBulkRequest {
                foreach ($Request in $Requests) {
                    $Id = [regex]::Match($Request.url, "configurationSettings\('(.+)'\)").Groups[1].Value
                    if ($script:Definitions[$Id]) { [pscustomobject]@{ id = $Request.id; status = 200; body = $script:Definitions[$Id] } }
                    else { [pscustomobject]@{ id = $Request.id; status = 404; body = $null } }
                }
            }
            Mock Get-CIPPIntuneDefinitionIndex {
                $Index = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($Id in $script:Definitions.Keys) { $Index[$Id] = @{ displayName = $script:Definitions[$Id].displayName } }
                $Index
            }
            $script:GpoSettings = @{
                UserRights      = @{ SeCreateTokenPrivilege = @() }
                Account         = @{ PasswordComplexity = 1 }
                SecurityOptions = @{ 'Network security: LDAP client signing requirements' = @{ DisplayName = 'Network security: LDAP client signing requirements'; Number = 1 }; LSAAnonymousNameLookup = @{ Number = 0 } }
            }
            $script:Security = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report 'security-gpo') -TenantFilter 'contoso.onmicrosoft.com' -GpoSettings $script:GpoSettings
            $script:SecurityFlat = Get-FlatSetting ($script:Security.policy | ConvertTo-Json -Depth 30 | ConvertFrom-Json)
            $script:Option = 'device_vendor_msft_policy_config_localpoliciessecurityoptions_'
        }

        It 'does not reverse an ADMX setting whose CSP name starts with Allow' {
            $script:SecurityFlat | Should -Contain '/device_vendor_msft_policy_config_admx_credssp_allowencryptionoracle=device_vendor_msft_policy_config_admx_credssp_allowencryptionoracle_1'
        }

        It 'moves a child to the top level when its Intune setting does not depend on the parent' {
            $script:SecurityFlat -like '/device_vendor_msft_policy_config_smartscreen_preventoverrideforfilesinshell=*' | Should -Not -BeNullOrEmpty
            $script:SecurityFlat -like '/device_vendor_msft_policy_config_smartscreen_enablesmartscreeninshell/*' | Should -BeNullOrEmpty
        }

        It 'matches true and false options' {
            $script:SecurityFlat | Should -Contain '/device_vendor_msft_passportforwork_biometrics_facialfeaturesuseenhancedantispoofing=device_vendor_msft_passportforwork_biometrics_facialfeaturesuseenhancedantispoofing_true'
        }

        It 'puts {tenantid} where the Windows Hello for Business path names a tenant' {
            $script:SecurityFlat -like '*/device_vendor_msft_passportforwork_{tenantid}_policies_requiresecuritydevice=*' | Should -Not -BeNullOrEmpty
        }

        It 'strips the quotes the GPO report puts around security policy strings' {
            $script:SecurityFlat | Should -Contain "/$($script:Option)accounts_renameadministratoraccount=X_Admin"
        }

        It 'matches security policy Group Policy analytics leaves out, with the raw GPO value' {
            $script:SecurityFlat | Should -Contain "/$($script:Option)networksecurity_ldapclientsigningrequirements=1"
            $script:SecurityFlat | Should -Contain '/device_vendor_msft_policy_config_devicelock_passwordcomplexity=1'
            $script:SecurityFlat -like "/$($script:Option)networkaccess_allowanonymoussidornametranslation=*_0" | Should -Not -BeNullOrEmpty
            $script:Security.migrated.Where({ $_.setting -eq 'PasswordComplexity' }).note | Should -BeLike 'Matched by CIPP*'
        }

        It 'reports a right granted to no one instead of sending an empty list' {
            $script:Security.notMigrated.Where({ $_.setting -eq 'SeCreateTokenPrivilege' }).reason | Should -Be 'This GPO sets an empty list (no one, or nothing), which Intune cannot store.'
            $script:SecurityFlat -like '*userrights_createtoken*' | Should -BeNullOrEmpty
        }

        It 'reports a raw value outside the range Intune allows' {
            $Settings = @{ SecurityOptions = @{ 'Network security: LDAP client signing requirements' = @{ DisplayName = 'Network security: LDAP client signing requirements'; Number = 9 } } }
            $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report 'security-gpo') -TenantFilter 'contoso.onmicrosoft.com' -GpoSettings $Settings
            $Result.notMigrated.Where({ $_.setting -eq 'Network security: LDAP client signing requirements' }).reason | Should -Be 'CIPP could not translate this Group Policy value for Intune.'
        }
    }

    It 'reports a setting the tenant has no definition for instead of sending it' {
        Mock New-GraphBulkRequest { foreach ($Request in $Requests) { [pscustomobject]@{ id = $Request.id; status = 404; body = $null } } }
        $Result = ConvertFrom-CIPPGroupPolicyMigrationReport -Report (Get-Report 'sample-gpo') -TenantFilter 'contoso.onmicrosoft.com'
        $Result.policy.settings.Count | Should -Be 0
        $Result.migrated.Count | Should -Be 0
        @($Result.notMigrated.Where({ $_.reason -eq 'This tenant has no matching Intune setting.' })).Count | Should -Be 8
    }
}

Describe 'Invoke-ExecGPOImport' {
    BeforeAll {
        $script:Content = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes('<GPO />'))
        function New-Request([hashtable]$Extra = @{}) {
            $Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; content = $script:Content; fileName = 'gpo.xml' }
            foreach ($Key in $Extra.Keys) { $Body[$Key] = $Extra[$Key] }
            [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecGPOImport' }; Headers = @{}; Body = [pscustomobject]$Body }
        }
    }

    BeforeEach {
        Mock Write-LogMessage {}
        Mock New-GraphPOSTRequest { [pscustomobject]@{ value = 'report-1_OU=CIPP-1' } } -ParameterFilter { $uri -like '*/createMigrationReport' }
        Mock New-GraphPOSTRequest {} -ParameterFilter { $type -eq 'DELETE' }
        Mock New-GraphGetRequest { Get-Report 'sample-gpo' }
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) {
                $Id = [regex]::Match($Request.url, "configurationSettings\('(.+)'\)").Groups[1].Value
                [pscustomobject]@{ id = $Request.id; status = 200; body = $script:Definitions[$Id] }
            }
        }
    }

    It 'returns 400 without calling Graph when <Case>' -ForEach @(
        @{ Case = 'no tenant is chosen'; Body = @{ tenantFilter = $null } }
        @{ Case = 'no file is uploaded'; Body = @{ content = $null } }
        @{ Case = 'the file is not base64'; Body = @{ content = 'not base64 !' } }
    ) {
        $Response = Invoke-ExecGPOImport -Request (New-Request $Body)
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'returns the converted policy and deletes the temporary report' {
        $Response = Invoke-ExecGPOImport -Request (New-Request)
        $Response.StatusCode | Should -Be 200
        $Result = $Response.Body.Results
        $Result.displayName | Should -Be 'CIPP GPO Migration Test'
        $Result.tenantFilter | Should -Be 'contoso.onmicrosoft.com'
        $Result.settingCount | Should -Be 8
        $Result.totalCount | Should -Be 9
        ($Result.RawJSON | ConvertFrom-Json).settings.Count | Should -Be 7
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like '*/createMigrationReport' -and $tenantid -eq 'contoso.onmicrosoft.com' -and
            ($body | ConvertFrom-Json).groupPolicyObjectFile.ouDistinguishedName -like 'OU=CIPP-*' -and
            ($body | ConvertFrom-Json).groupPolicyObjectFile.content -eq $script:Content
        }
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'DELETE' -and $uri -like '*/groupPolicyMigrationReports/report-1_OU=CIPP-1' }
    }

    It 'passes the user rights of the uploaded GPO on by SID' {
        Mock ConvertFrom-CIPPGroupPolicyMigrationReport { [pscustomobject]@{ displayName = 'x'; policy = @{}; migrated = @(); notMigrated = @() } }
        $Xml = @'
<?xml version="1.0" encoding="utf-16"?>
<GPO xmlns="http://www.microsoft.com/GroupPolicy/Settings"><Computer><ExtensionData>
<Extension xmlns:q1="http://www.microsoft.com/GroupPolicy/Settings/Security">
<q1:UserRightsAssignment><q1:Name>SeDenyInteractiveLogonRight</q1:Name>
<q1:Member><SID xmlns="http://www.microsoft.com/GroupPolicy/Types">S-1-5-32-546</SID><Name xmlns="http://www.microsoft.com/GroupPolicy/Types">BUILTIN\Guests</Name></q1:Member>
<q1:Member><Name xmlns="http://www.microsoft.com/GroupPolicy/Types">LocalAccount</Name></q1:Member>
</q1:UserRightsAssignment></Extension></ExtensionData></Computer></GPO>
'@
        $Bytes = [Text.Encoding]::Unicode.GetPreamble() + [Text.Encoding]::Unicode.GetBytes($Xml)
        $Response = Invoke-ExecGPOImport -Request (New-Request @{ content = [Convert]::ToBase64String($Bytes) })
        $Response.StatusCode | Should -Be 200
        Should -Invoke ConvertFrom-CIPPGroupPolicyMigrationReport -Times 1 -Exactly -ParameterFilter {
            ($GpoSettings.UserRights.SeDenyInteractiveLogonRight -join '|') -eq '*S-1-5-32-546|LocalAccount'
        }
    }

    It 'returns 500 and still deletes the temporary report when reading it fails' {
        Mock New-GraphGetRequest { throw 'Graph refused the request' }
        $Response = Invoke-ExecGPOImport -Request (New-Request)
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Could not convert the Group Policy report gpo.xml*Graph refused the request'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'DELETE' }
    }
}
