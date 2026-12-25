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
            $Out.Add("$Key=$(($Instance.choiceSettingValue ?? $Instance.simpleSettingValue).value)")
            foreach ($Child in @($Instance.choiceSettingValue.children)) { if ($Child) { $Stack.Push(@($Key, $Child)) } }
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

    It 'returns 500 and still deletes the temporary report when reading it fails' {
        Mock New-GraphGetRequest { throw 'Graph refused the request' }
        $Response = Invoke-ExecGPOImport -Request (New-Request)
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Could not convert the Group Policy report gpo.xml*Graph refused the request'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'DELETE' }
    }
}
