# Pester tests for the app registration copy in Invoke-ExecCreateAppTemplate.

BeforeAll {
    $script:SavedTenantId = $env:TenantID
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function New-GraphBulkRequest { param($tenantid, $Requests, $NoAuthCheck, $AsApp, $Version) }
    function New-GraphGetRequest { param($uri, $tenantid, $NoAuthCheck, $AsApp) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $NoAuthCheck, $AsApp, $type, $body) }
    function Get-Tenants { param($TenantFilter) }
    function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $LogData) }
    function Get-NormalizedError { param($Message) $Message }
    function Get-CippException { param($Exception) }

    $EndpointPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecCreateAppTemplate.ps1' -File |
        Select-Object -First 1 -ExpandProperty FullName
    . ([ScriptBlock]::Create((Get-Content -LiteralPath $EndpointPath -Raw)))

    function Invoke-Copy {
        $Request = [pscustomobject]@{
            Headers = @{}
            Body    = [pscustomobject]@{ TenantFilter = 'contoso.com'; AppId = 'source-app-id'; DisplayName = 'Portal'; Type = 'application' }
        }
        Invoke-ExecCreateAppTemplate -Request $Request -TriggerMetadata @{ FunctionName = 'ExecCreateAppTemplate' }
    }
}

AfterAll {
    $env:TenantID = $script:SavedTenantId
}

Describe 'ExecCreateAppTemplate copies an app registration to the partner tenant' {
    BeforeEach {
        $env:TenantID = 'partner-tenant-id'
        $script:Created = $null
        $script:SourceApp = @{
            id                     = 'source-object-id'
            appId                  = 'source-app-id'
            displayName            = 'Portal'
            signInAudience         = 'AzureADMultipleOrgs'
            requiredResourceAccess = @()
            identifierUris         = @('api://source-app-id')
            passwordCredentials    = @(@{ keyId = 'secret-key-id' })
            keyCredentials         = @(@{ keyId = 'cert-key-id' })
            web                    = @{
                redirectUris          = @('https://portal.contoso.com/auth')
                redirectUriSettings   = @(@{ uri = 'https://portal.contoso.com/auth'; index = $null })
                logoutUrl             = 'https://portal.contoso.com/logout'
                implicitGrantSettings = @{ enableIdTokenIssuance = $true; enableAccessTokenIssuance = $false }
            }
            spa                    = @{ redirectUris = @('https://portal.contoso.com/spa') }
            publicClient           = @{ redirectUris = @('http://localhost') }
            api                    = @{
                acceptMappedClaims          = $true
                requestedAccessTokenVersion = 2
                knownClientApplications     = @('customer-client-id')
                preAuthorizedApplications   = @(@{ appId = 'customer-client-id'; delegatedPermissionIds = @('scope-id') })
                oauth2PermissionScopes      = @(@{ id = 'scope-id'; value = 'Orders.Read'; isEnabled = $true })
            }
            appRoles               = @(@{ id = 'role-id'; value = 'Orders.Admin'; isEnabled = $true; origin = 'Application' })
        }

        # Graph returns only the selected properties, and beta adds some that v1.0 does not accept
        Mock New-GraphBulkRequest {
            $Selected = ($Requests[0].url -split 'select=')[1] -split ','
            $App = $script:SourceApp | ConvertTo-Json -Depth 10 | ConvertFrom-Json | Select-Object -Property $Selected
            if ($Version -ne 'v1.0') {
                foreach ($Platform in @($App.web, $App.spa, $App.publicClient) -ne $null) {
                    $Platform | Add-Member -NotePropertyName enabledResponseModes -NotePropertyValue 'all'
                }
            }
            [pscustomobject]@{ id = 'app'; status = 200; body = $App }
            [pscustomobject]@{ id = 'splist'; status = 200; body = [pscustomobject]@{ value = @() } }
        }
        Mock New-GraphGetRequest { }
        Mock New-GraphPOSTRequest {
            if ($uri -like '*/applications') { $script:Created = $body | ConvertFrom-Json }
            [pscustomobject]@{ appId = 'new-app-id' }
        }
        Mock Get-Tenants { [pscustomobject]@{ customerId = 'customer-tenant-id' } }
        Mock Get-CIPPTable { @{} }
        Mock Add-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
    }

    It 'brings the redirect URIs, app roles and exposed scopes along' {
        (Invoke-Copy).StatusCode | Should -Be 200

        $script:Created.web.redirectUris | Should -Be 'https://portal.contoso.com/auth'
        $script:Created.spa.redirectUris | Should -Be 'https://portal.contoso.com/spa'
        $script:Created.publicClient.redirectUris | Should -Be 'http://localhost'
        $script:Created.appRoles.value | Should -Be 'Orders.Admin'
        $script:Created.api.oauth2PermissionScopes.value | Should -Be 'Orders.Read'
        $script:Created.api.requestedAccessTokenVersion | Should -Be 2
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/v1.0/applications' -and $tenantid -eq 'partner-tenant-id' }
    }

    It 'sends nothing Graph v1.0 refuses on create' {
        $null = Invoke-Copy

        $script:Created.web.PSObject.Properties.Name | Should -Be 'redirectUris'
        foreach ($Platform in 'web', 'spa', 'publicClient') {
            $script:Created.$Platform.PSObject.Properties.Name | Should -Not -Contain 'enabledResponseModes'
        }
        $script:Created.appRoles[0].PSObject.Properties.Name | Should -Not -Contain 'origin'
    }

    It 'leaves credentials, identifiers and trusted client apps behind' {
        $null = Invoke-Copy

        $Names = $script:Created.PSObject.Properties.Name
        foreach ($Property in 'passwordCredentials', 'keyCredentials', 'identifierUris', 'appId', 'id') {
            $Names | Should -Not -Contain $Property
        }
        $script:Created.api.PSObject.Properties.Name | Should -Be @('requestedAccessTokenVersion', 'oauth2PermissionScopes')
    }

    It 'sends percent signs so that they are not taken for CIPP variables' {
        $script:SourceApp.appRoles[0].description = 'Reads %tenantid%'
        $null = Invoke-Copy

        $script:Created.appRoles[0].description | Should -Be 'Reads %tenantid%'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/applications' -and $body -notmatch '%' }
    }

    It 'copies an app without redirect URIs, roles or scopes' {
        $script:SourceApp.web = @{ redirectUris = @(); redirectUriSettings = @() }
        $script:SourceApp.spa = @{ redirectUris = @() }
        $script:SourceApp.publicClient = @{ redirectUris = @() }
        $script:SourceApp.api = @{ requestedAccessTokenVersion = $null; oauth2PermissionScopes = @() }
        $script:SourceApp.appRoles = @()

        (Invoke-Copy).StatusCode | Should -Be 200
        $script:Created.displayName | Should -Be 'Portal'
        $script:Created.web.PSObject.Properties.Name | Should -Not -Contain 'redirectUriSettings'
    }
}
