# Pester tests for Invoke-AddIntuneReusableSetting
# Validates create path, compliance short-circuit, and validation

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    # Resolve by name under Modules/ so the test survives the function moving between modules.
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-AddIntuneReusableSetting.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Invoke-AddIntuneReusableSetting.ps1 under Modules/' }

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) $script:lastFilter = $Filter; return $script:templateRow }
    function New-GraphGETRequest { param($Uri, $tenantid) $script:lastGet = $Uri; return $script:existingSettings }
    function Compare-CIPPIntuneObject { param($ReferenceObject, $DifferenceObject, $compareType) if ($script:compareThrows) { throw 'compare broke' }; return $script:compareResult }
    function New-GraphPOSTRequest {
        param($Uri, $tenantid, $type, $body)
        if ($tenantid -in $script:failingTenants) { throw "Graph refused $tenantid" }
        $script:lastPost = @{ Uri = $Uri; Type = $type; Body = $body }
        $script:postedTenants += $tenantid
    }
    function Get-Tenants { @([pscustomobject]@{ defaultDomainName = 'contoso.com' }, [pscustomobject]@{ defaultDomainName = 'fabrikam.com' }) }
    function Write-LogMessage { param($headers, $API, $message, $sev, $LogData) $script:logs += $message }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    . $FunctionPath
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Get-CippBulkStatusCode.ps1' -File | Select-Object -First 1 -ExpandProperty FullName)

    function New-DeployRequest {
        param([string[]]$Tenants)
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'AddIntuneReusableSetting' }
            Headers = @{}
            Body    = [pscustomobject]@{
                tenantFilter = @($Tenants | ForEach-Object { [pscustomobject]@{ value = $_; label = $_ } })
                TemplateId   = 'template-1'
            }
        }
    }
}

Describe 'Invoke-AddIntuneReusableSetting' {
    BeforeEach {
        $script:lastFilter = $null
        $script:templateRow = [pscustomobject]@{
            RawJSON     = '{"displayName":"Reusable One","setting":"value"}'
            DisplayName = 'Reusable One'
        }
        $script:existingSettings = @()
        $script:compareResult = $null
        $script:compareThrows = $false
        $script:lastPost = $null
        $script:postedTenants = @()
        $script:failingTenants = @()
        $script:logs = @()
    }

    It 'creates a new reusable setting when none exist' {
        $request = [pscustomobject]@{
            Params = @{ CIPPEndpoint = 'AddIntuneReusableSetting' }
            Headers = @{ Authorization = 'token' }
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                TemplateId   = 'template-1'
            }
        }

        $response = Invoke-AddIntuneReusableSetting -Request $request -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $response.Body.Results.resultText | Should -Match 'Created reusable setting'
        $lastPost.Type | Should -Be 'POST'
        $lastPost.Uri | Should -Match '/reusablePolicySettings$'
        $lastPost.Body | Should -Match 'displayName":"Reusable One"'
        $logs | Should -Not -BeNullOrEmpty
    }

    It 'returns OK and does not post when the setting is already compliant' {
        $script:existingSettings = @([pscustomobject]@{ id = 'existing'; displayName = 'Reusable One'; version = 1 })
        $script:compareResult = $null

        $request = [pscustomobject]@{
            Params = @{ CIPPEndpoint = 'AddIntuneReusableSetting' }
            Headers = @{}
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                TemplateId   = 'template-1'
            }
        }

        $response = Invoke-AddIntuneReusableSetting -Request $request -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $response.Body.Results.resultText | Should -Match 'already compliant'
        $lastPost | Should -BeNullOrEmpty
        # Graph leaves the configuration out unless it is selected, and then nothing is ever compliant
        $lastGet | Should -Match '\$select=[^&]*settingInstance'
    }

    It 'returns BadRequest when tenantFilter is missing' {
        $request = [pscustomobject]@{ Params = @{}; Body = [pscustomobject]@{ TemplateId = 'template-1' } }

        $response = Invoke-AddIntuneReusableSetting -Request $request -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        $response.Body.Results | Should -Match 'tenantFilter is required'
    }

    It 'deploys to every selected tenant and returns a result for each' {
        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants 'contoso.com', 'fabrikam.com') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $postedTenants | Should -Be @('contoso.com', 'fabrikam.com')
        $response.Body.Results.state | Should -Be @('success', 'success')
        $response.Body.Results[1].resultText | Should -Match 'fabrikam.com'
    }

    It 'keeps deploying when one tenant fails and names the failed tenant' {
        $script:failingTenants = @('contoso.com')

        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants 'contoso.com', 'fabrikam.com') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::MultiStatus)
        $postedTenants | Should -Be @('fabrikam.com')
        $response.Body.Results.state | Should -Be @('error', 'success')
        $response.Body.Results[0].resultText | Should -Match 'contoso.com'
    }

    It 'returns 500 with a result for each tenant when all of them fail' {
        $script:failingTenants = @('contoso.com', 'fabrikam.com')

        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants 'contoso.com', 'fabrikam.com') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
        $response.Body.Results.state | Should -Be @('error', 'error')
    }

    It 'updates the setting with the same name when it differs' {
        $script:existingSettings = @(
            [pscustomobject]@{ id = 'other'; displayName = 'Reusable Two' }
            [pscustomobject]@{ id = 'existing'; displayName = 'Reusable One' }
        )
        $script:compareResult = @([pscustomobject]@{ Property = 'setting' })

        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants 'contoso.com', 'fabrikam.com') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $postedTenants | Should -Be @('contoso.com', 'fabrikam.com')
        $lastPost.Type | Should -Be 'PUT'
        $lastPost.Uri | Should -Match '/reusablePolicySettings/existing$'
    }

    It 'reports an error, not a compliant setting, when the comparison fails' {
        $script:existingSettings = @([pscustomobject]@{ id = 'existing'; displayName = 'Reusable One' })
        $script:compareThrows = $true

        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants 'contoso.com') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
        $response.Body.Results.state | Should -Be 'error'
    }

    It 'never sends a blank tenant to Graph' {
        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants 'contoso.com', '', $null, ' ') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $postedTenants | Should -Be @('contoso.com')

        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants '') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
    }

    It 'expands AllTenants to every tenant' {
        $response = Invoke-AddIntuneReusableSetting -Request (New-DeployRequest -Tenants 'AllTenants') -TriggerMetadata $null

        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $postedTenants | Should -Be @('contoso.com', 'fabrikam.com')
    }
}
