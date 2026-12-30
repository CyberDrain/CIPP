BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    foreach ($Name in 'New-CIPPCatalogSettingInstance', 'ConvertFrom-CIPPPlistDict', 'ConvertTo-CIPPPlistSettingInstance', 'ConvertFrom-CIPPMobileConfig', 'Get-CippErrorStatusCode', 'Invoke-ExecMobileConfigImport') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" -File | Select-Object -First 1 -ExpandProperty FullName)
    }

    $script:Fixtures = Join-Path $RepoRoot 'Tests/Fixtures/MobileConfig'
    # The committed setting definitions, as the endpoint reads them.
    $script:RootPath = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot

    function Get-Profile($Name) { [System.IO.File]::ReadAllBytes((Join-Path $script:Fixtures "$Name.mobileconfig")) }
    function Get-ProfileText($Name) { [System.IO.File]::ReadAllText((Join-Path $script:Fixtures "$Name.mobileconfig")) }
    function Convert-Profile([byte[]]$Bytes) { ConvertFrom-CIPPMobileConfig -Bytes $Bytes -FileName 'profile.mobileconfig' }
    # Every setting as "<parent path>/<definition id>=<value>", ids shortened to the part after the payload type.
    function Get-FlatSetting($Result) {
        $Policy = $Result.catalog.RawJSON | ConvertFrom-Json
        $Out = [System.Collections.Generic.List[string]]::new()
        $Stack = [System.Collections.Generic.Stack[object]]::new()
        foreach ($Setting in $Policy.settings) { $Stack.Push(@('', $Setting.settingInstance)) }
        while ($Stack.Count) {
            $Path, $Instance = $Stack.Pop()
            $Key = "$Path/$($Instance.settingDefinitionId -replace '^com\.apple\.(managedclient\.preferences|[a-z.-]+)_', '')"
            $Value = if ($Instance.simpleSettingCollectionValue) { $Instance.simpleSettingCollectionValue.value -join ',' }
            elseif ($Instance.groupSettingCollectionValue) { "$(@($Instance.groupSettingCollectionValue).Count) entries" }
            else { ($Instance.choiceSettingValue ?? $Instance.simpleSettingValue).value -replace '^com\.apple\..*_', '' }
            $Out.Add("$Key=$Value")
            foreach ($Child in @($Instance.choiceSettingValue.children) + @($Instance.groupSettingCollectionValue.children)) { if ($Child) { $Stack.Push(@($Key, $Child)) } }
        }
        @($Out | Sort-Object)
    }
    function Get-CustomProfile($Result) {
        $Custom = $Result.custom.RawJSON | ConvertFrom-Json
        [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Custom.payload))
    }
}

Describe 'ConvertFrom-CIPPMobileConfig' {

    Context 'an agent profile' {
        BeforeAll {
            $script:Agent = Convert-Profile (Get-Profile 'agent')
            $script:AgentFlat = Get-FlatSetting $script:Agent
        }

        It 'moves every Apple payload to the settings catalog and keeps the vendor payload as a custom profile' {
            $script:Agent.payloads.result | Should -Be @('Settings catalog', 'Settings catalog', 'Settings catalog', 'Settings catalog', 'Settings catalog', 'Custom profile')
            $script:Agent.notMigrated.reason | Should -Be "Intune's settings catalog has no settings for com.contoso.agent."
            ($script:Agent.catalog.RawJSON | ConvertFrom-Json).platforms | Should -Be 'macOS'
        }

        It 'builds a privacy (PPPC) list entry per app, with choices matched to their options' {
            $Base = '/com.apple.tcc.configuration-profile-policy/services/services_systempolicyallfiles'
            $script:AgentFlat | Should -Contain "$Base=2 entries"
            $script:AgentFlat | Should -Contain "$Base/services_systempolicyallfiles_item_identifier=/Library/Contoso/agentd"
            $script:AgentFlat | Should -Contain "$Base/services_systempolicyallfiles_item_identifiertype=1"
            $script:AgentFlat | Should -Contain "$Base/services_systempolicyallfiles_item_allowed=true"
            $script:AgentFlat | Should -Contain "$Base/services_systempolicyallfiles_item_staticcode=false"
            $script:AgentFlat | Should -Contain '/com.apple.tcc.configuration-profile-policy/services/services_accessibility/services_accessibility_item_authorization=2'
        }

        It 'stores a dictionary keyed by team as one entry per team' {
            $script:AgentFlat | Should -Contain '/com.apple.system-extension-policy/allowedsystemextensions/allowedsystemextensions_generickey_keytobereplaced=ABCDE12345'
            $script:AgentFlat | Should -Contain '/com.apple.system-extension-policy/allowedsystemextensions/allowedsystemextensions_generickey=com.contoso.agent.extension,com.contoso.agent.network'
            $script:AgentFlat | Should -Contain '/com.apple.servicemanagement/rules/rules_item_ruletype=4'
        }

        It 'leaves out comments and iPhone-only keys, and says so' {
            @($script:Agent.migrated.Where({ $_.note })).setting | Should -Be @('Services/SystemPolicyAllFiles[0]/Comment', 'NotificationSettings[0]/ShowInCarPlay', 'FilterBrowsers')
            $script:AgentFlat -match 'comment=Lets the agent' | Should -BeNullOrEmpty
        }

        It 'keeps only the payloads that did not move in the custom profile' {
            $Xml = Get-CustomProfile $script:Agent
            $Xml | Should -Match '<string>com.contoso.agent</string>'
            $Xml | Should -Not -Match 'TCC.configuration-profile-policy'
            ($script:Agent.custom.RawJSON | ConvertFrom-Json).displayName | Should -Be 'Contoso Agent - Custom'
            ($script:Agent.custom.RawJSON | ConvertFrom-Json).deploymentChannel | Should -Be 'deviceChannel'
        }
    }

    Context 'a settings profile' {
        BeforeAll {
            $script:Settings = Convert-Profile (Get-Profile 'settings')
            $script:SettingsFlat = Get-FlatSetting $script:Settings
        }

        It 'converts every payload' {
            $script:Settings.payloads.result | Should -Be @('Settings catalog', 'Settings catalog', 'Settings catalog', 'Settings catalog')
            $script:Settings.custom | Should -BeNullOrEmpty
        }

        It 'maps a Defender payload onto its preference settings, nesting an exclusion under its type' {
            $script:SettingsFlat | Should -Contain '/enforcementlevel_antivirusengine=2'
            $script:SettingsFlat | Should -Contain '/enforcementlevel_tamperprotection=2'
            $script:SettingsFlat | Should -Contain '/exclusions/exclusions_item_$type/exclusions_item_path=/Library/Contoso'
            $script:SettingsFlat | Should -Contain '/exclusions/exclusions_item_$type/exclusions_item_isdirectory=true'
        }

        It 'splits an MCX payload over the roots its keys belong to' {
            $script:SettingsFlat | Should -Contain '/com.apple.mcx-timeserver/timeserver=time.apple.com'
            $script:SettingsFlat | Should -Contain '/com.apple.mcx-fdefilevaultoptions/dontallowfdedisable=true'
        }

        It 'types extension data by its plist type' {
            $Base = '/com.apple.extensiblesso/extensiondata/ignored_$typepicker'
            $script:SettingsFlat | Should -Contain "$Base/extensiondata_generickey_string=com.microsoft.,com.apple."
            $script:SettingsFlat | Should -Contain "$Base/extensiondata_generickey_integer=1"
            $script:SettingsFlat | Should -Contain "$Base/extensiondata_generickey_boolean=true"
            $script:SettingsFlat -like '*kerberos*' | Should -BeNullOrEmpty
        }

        It 'converts an Apple domain set through Custom Settings like its own payload' {
            $script:SettingsFlat | Should -Contain '/com.apple.dock/tilesize=48'
            $script:SettingsFlat | Should -Contain '/com.apple.dock/orientation=1'
        }
    }

    It 'keeps a payload whole in the custom profile when one key has no setting' {
        $Text = (Get-ProfileText 'agent').Replace('<key>AllowUserOverrides</key>', '<key>AllowedKernelExtensions</key><true/><key>AllowUserOverrides</key>')
        $Result = Convert-Profile ([System.Text.Encoding]::UTF8.GetBytes($Text))
        $Result.payloads[1].result | Should -Be 'Custom profile'
        @($Result.notMigrated.Where({ $_.setting -eq 'AllowedKernelExtensions' })).reason | Should -Be 'Intune has no setting for this key.'
        Get-CustomProfile $Result | Should -Match 'AllowedTeamIdentifiers'
        (Get-FlatSetting $Result) -like '/com.apple.system-extension-policy*' | Should -BeNullOrEmpty
    }

    It 'keeps a payload whole when it leaves out a key Intune requires' {
        $Text = (Get-ProfileText 'agent').Replace('<key>CodeRequirement</key>
						<string>identifier "com.contoso.remote" and anchor apple generic</string>', '')
        $Result = Convert-Profile ([System.Text.Encoding]::UTF8.GetBytes($Text))
        $Result.payloads[0].result | Should -Be 'Custom profile'
        @($Result.notMigrated.Where({ $_.payload -eq 'Privacy Preferences Policy Control' })).reason | Should -Be 'Intune requires this setting here, and the profile leaves it out.'
    }

    It 'reports a value Intune has no option for' {
        $Text = (Get-ProfileText 'agent').Replace('<string>TeamIdentifier</string>', '<string>Everything</string>')
        $Result = Convert-Profile ([System.Text.Encoding]::UTF8.GetBytes($Text))
        @($Result.notMigrated.Where({ $_.payload -eq 'Background items' })).reason | Should -Be "Intune has no option 'Everything' for this setting."
    }

    It 'reads a signed profile' {
        $Key = [System.Security.Cryptography.RSA]::Create(2048)
        $Request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=Contoso Profiles', $Key, 'SHA256', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $Cert = $Request.CreateSelfSigned([datetimeoffset]::Now.AddDays(-1), [datetimeoffset]::Now.AddDays(1))
        $Cms = [System.Security.Cryptography.Pkcs.SignedCms]::new([System.Security.Cryptography.Pkcs.ContentInfo]::new((Get-Profile 'agent')))
        $Cms.ComputeSignature([System.Security.Cryptography.Pkcs.CmsSigner]::new($Cert))
        $Result = Convert-Profile $Cms.Encode()
        $Result.displayName | Should -Be 'Contoso Agent'
        @($Result.payloads.Where({ $_.result -eq 'Settings catalog' })).Count | Should -Be 5
    }

    It 'reads a profile that names a payload type at the top instead of Configuration' {
        $Text = (Get-ProfileText 'agent').Replace("<string>Configuration</string>", '<string>com.apple.TCC.configuration-profile-policy</string>')
        $Result = Convert-Profile ([System.Text.Encoding]::UTF8.GetBytes($Text))
        $Result.payloadCount | Should -Be 6
    }

    It 'rejects <Name>' -ForEach @(
        @{ Name = 'a binary property list'; Bytes = [System.Text.Encoding]::ASCII.GetBytes('bplist00rest'); Message = '*binary property list*' }
        @{ Name = 'a file that is not a profile'; Bytes = [byte[]](0x01, 0x02, 0x03); Message = '*not a configuration profile*' }
        @{ Name = 'malformed XML'; Bytes = [System.Text.Encoding]::UTF8.GetBytes('<plist><dict><key>PayloadType</key></plist>'); Message = '*not valid XML*' }
        @{ Name = 'keys written in the wrong case'; Bytes = [System.Text.Encoding]::UTF8.GetBytes('<plist><dict><key>payloadtype</key><string>Configuration</string></dict></plist>'); Message = '*no PayloadType*' }
    ) {
        { Convert-Profile $Bytes } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage $Message
    }
}

Describe 'Invoke-ExecMobileConfigImport' {
    BeforeAll {
        function New-Request($Body) { [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecMobileConfigImport' }; Headers = @{}; Body = $Body } }
        $script:Content = [Convert]::ToBase64String((Get-Profile 'agent'))
    }
    BeforeEach {
        Mock Write-LogMessage {}
    }

    It 'returns 400 when <Name>' -ForEach @(
        @{ Name = 'no file is uploaded'; Body = @{ fileName = 'agent.mobileconfig' } }
        @{ Name = 'the upload is not base64'; Body = @{ content = '***' } }
    ) {
        $Response = Invoke-ExecMobileConfigImport -Request (New-Request $Body)
        $Response.StatusCode | Should -Be ([HttpStatusCode]::BadRequest)
        Should -Invoke Write-LogMessage -Times 0
    }

    It 'returns 400 and logs a warning for a file that is not a profile' {
        $Response = Invoke-ExecMobileConfigImport -Request (New-Request @{ content = 'AQID'; fileName = 'x.mobileconfig' })
        $Response.StatusCode | Should -Be ([HttpStatusCode]::BadRequest)
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'returns 500 and logs an error when the setting definitions are missing' {
        $env:CIPPRootPath = $TestDrive
        try {
            $Response = Invoke-ExecMobileConfigImport -Request (New-Request @{ content = $script:Content; fileName = 'agent.mobileconfig' })
        } finally {
            $env:CIPPRootPath = $RepoRoot
        }
        $Response.StatusCode | Should -Be ([HttpStatusCode]::InternalServerError)
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Error' }
    }

    It 'returns the catalog policy, the custom profile and the rows' {
        $Response = Invoke-ExecMobileConfigImport -Request (New-Request @{ content = $script:Content; fileName = 'agent.mobileconfig' })
        $Response.StatusCode | Should -Be ([HttpStatusCode]::OK)
        $Results = $Response.Body.Results
        $Results.catalog.displayName | Should -Be 'Contoso Agent'
        $Results.custom.payloadCount | Should -Be 1
        $Results.migrated.Count | Should -BeGreaterThan 20
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Info' }
    }
}

AfterAll {
    $env:CIPPRootPath = $script:RootPath
}
