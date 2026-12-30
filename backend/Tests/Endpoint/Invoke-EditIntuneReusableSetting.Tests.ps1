BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-EditIntuneReusableSetting.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Invoke-EditIntuneReusableSetting.ps1 under Modules/' }

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    . $FunctionPath

    # Shape of a RawJSON row from Invoke-ListIntuneReusableSettings
    $script:LiveJson = @{
        '@odata.context'                    = 'https://graph.microsoft.com/beta/$metadata#deviceManagement/reusablePolicySettings/$entity'
        id                                  = '11111111-2222-3333-4444-555555555555'
        displayName                         = 'Old name'
        description                         = 'Old description'
        settingDefinitionId                 = 'definition-1'
        version                             = 3
        referencingConfigurationPolicyCount = 2
        createdDateTime                     = '0001-01-01T00:00:00Z'
        lastModifiedDateTime                = '2026-12-28T21:51:45Z'
        settingInstance                     = @{
            settingDefinitionId         = 'definition-1'
            groupSettingCollectionValue = @(@{ children = @(@{ simpleSettingValue = @{ value = 'example.com' } }) })
        }
    } | ConvertTo-Json -Depth 20 -Compress

    function New-EditRequest {
        param([hashtable]$Override = @{})
        $Body = @{
            tenantFilter = 'contoso.com'
            ID           = '11111111-2222-3333-4444-555555555555'
            displayName  = 'New name'
            description  = 'New description'
            rawJSON      = $script:LiveJson
        }
        foreach ($Key in $Override.Keys) { $Body[$Key] = $Override[$Key] }
        [pscustomobject]@{ Params = @{ CIPPEndpoint = 'EditIntuneReusableSetting' }; Headers = @{}; Body = [pscustomobject]$Body }
    }
}

Describe 'Invoke-EditIntuneReusableSetting' {
    BeforeEach {
        $script:Sent = $null
        Mock New-GraphPOSTRequest { $script:SentText = $body; $script:Sent = $body | ConvertFrom-Json -Depth 50 }
        Mock Write-LogMessage {}
    }

    It 'updates the setting by id with the edited values and none of the read-only properties' {
        $Response = Invoke-EditIntuneReusableSetting -Request (New-EditRequest)

        $Response.StatusCode | Should -Be 200
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $type -eq 'PUT' -and $tenantid -eq 'contoso.com' -and $uri -eq 'https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings/11111111-2222-3333-4444-555555555555'
        }
        $Sent.displayName | Should -Be 'New name'
        $Sent.description | Should -Be 'New description'
        $Sent.settingInstance.groupSettingCollectionValue[0].children[0].simpleSettingValue.value | Should -Be 'example.com'
        $Sent.PSObject.Properties.Name | Sort-Object | Should -Be @('description', 'displayName', 'settingDefinitionId', 'settingInstance')
    }

    It 'clears the description when the form sends none' {
        $null = Invoke-EditIntuneReusableSetting -Request (New-EditRequest -Override @{ description = $null })

        $Sent.description | Should -BeExactly ''
    }

    It 'keeps a literal %tenantid% out of reach of the variable replacement' {
        $null = Invoke-EditIntuneReusableSetting -Request (New-EditRequest -Override @{ rawJSON = $LiveJson.Replace('example.com', '%tenantid%') })

        $SentText | Should -Not -Match '%'
        $Sent.settingInstance.groupSettingCollectionValue[0].children[0].simpleSettingValue.value | Should -Be '%tenantid%'
    }

    It 'refuses <Name> without calling Graph' -ForEach @(
        @{ Name = 'a missing ID'; Override = @{ ID = $null } }
        @{ Name = 'an ID that points at another Graph path'; Override = @{ ID = '../deviceConfigurations/11111111-2222-3333-4444-555555555555' } }
        @{ Name = 'an ID that is an object'; Override = @{ ID = [pscustomobject]@{} } }
        @{ Name = 'missing rawJSON'; Override = @{ rawJSON = $null } }
        @{ Name = 'a missing display name'; Override = @{ displayName = $null } }
        @{ Name = 'JSON that does not parse'; Override = @{ rawJSON = '{"settingInstance":' } }
        @{ Name = 'a missing tenant'; Override = @{ tenantFilter = $null } }
        @{ Name = 'a setting instance that is not an object'; Override = @{ rawJSON = '{"settingDefinitionId":"x","settingInstance":"text"}' } }
        @{ Name = 'JSON without a setting definition id'; Override = @{ rawJSON = '{"settingInstance":{"a":1}}' } }
        @{ Name = 'JSON without a setting instance'; Override = @{ rawJSON = '{"displayName":"x"}' } }
    ) {
        $Response = Invoke-EditIntuneReusableSetting -Request (New-EditRequest -Override $Override)

        $Response.StatusCode | Should -Be 400
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'returns 500 with the Graph error when Intune refuses the update' {
        Mock New-GraphPOSTRequest { throw 'Graph said no' }

        $Response = Invoke-EditIntuneReusableSetting -Request (New-EditRequest)

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -Match 'Graph said no'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $tenant -eq 'contoso.com' }
    }
}
