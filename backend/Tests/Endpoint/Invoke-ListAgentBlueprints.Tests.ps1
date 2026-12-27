BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    class HttpResponseContext { [object]$StatusCode; [object]$Body }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$ByTenant, [switch]$CountsOnly) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function New-GraphBulkRequest { param($tenantid, $Requests, $Version, $asapp) }
    function Get-CIPPRiskyPermissionCatalog { }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/AppPermissions/Get-CIPPAgentBlueprint.ps1')
    . (Get-ChildItem (Join-Path $RepoRoot 'Modules/CIPPCore') -Recurse -Filter 'Get-CippErrorStatusCode.ps1').FullName
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/AI/Invoke-ListAgentBlueprints.ps1')

    function Invoke-List($Query) { Invoke-ListAgentBlueprints -Request ([pscustomobject]@{ Query = $Query; Params = @{ CIPPEndpoint = 'ListAgentBlueprints' }; Headers = @{} }) }
}

Describe 'Invoke-ListAgentBlueprints' {
    BeforeEach {
        $Catalog = [pscustomobject]@{
            ApiByAppId  = @{ 'graph-app' = 'Microsoft Graph' }
            Application = [System.Collections.Generic.Dictionary[string, object]]::new()
            Delegated   = [System.Collections.Generic.Dictionary[string, object]]::new()
        }
        $Catalog.Application['Microsoft Graph|role-1'] = [pscustomobject]@{ impact = 'High' }
        Mock Get-CIPPRiskyPermissionCatalog { $Catalog }
        Mock New-CIPPDbRequest { [pscustomobject]@{ appId = 'agent-1'; lastSignInActivity = [pscustomobject]@{ lastSignInDateTime = '2026-12-01T00:00:00Z' } } }

        $script:Bodies = @{
            'blueprints'      = @([pscustomobject]@{ id = 'own'; appId = 'own'; displayName = 'Own'; passwordCredentials = @([pscustomobject]@{ keyId = 'k'; endDateTime = '2020-01-01T00:00:00Z' }) })
            'principals'      = @([pscustomobject]@{ id = 'sp-own'; appId = 'own'; accountEnabled = $true }, [pscustomobject]@{ id = 'sp-ext'; appId = 'ext'; displayName = 'Vendor'; accountEnabled = $false; publisherName = 'Vendor Inc' })
            'agents'          = @([pscustomobject]@{ id = 'a1'; appId = 'agent-1'; agentIdentityBlueprintId = 'own' })
            'sponsors|own'    = @([pscustomobject]@{ id = 'u1'; displayName = 'Megan'; userPrincipalName = 'megan@contoso.com' })
            'roles|own'       = @([pscustomobject]@{ resourceId = 'res'; appRoleId = 'role-1'; resourceDisplayName = 'Microsoft Graph' })
            'grants|own'      = @([pscustomobject]@{ resourceId = 'res'; consentType = 'Principal'; scope = ' User.Read ' })
        }
        $script:FailId = $null
        Mock New-GraphBulkRequest {
            foreach ($Call in $Requests) {
                if ($Call.id -eq $script:FailId) { [pscustomobject]@{ id = $Call.id; status = 403; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'Insufficient privileges' } } }; continue }
                $Body = if ($Call.id -eq 'res') { [pscustomobject]@{ id = 'res'; appId = 'graph-app'; displayName = 'Microsoft Graph'; appRoles = @([pscustomobject]@{ id = 'role-1'; value = 'Mail.Send' }); publishedPermissionScopes = @([pscustomobject]@{ id = 'scope-1'; value = 'User.Read' }) } } else { [pscustomobject]@{ value = @(foreach ($Row in $script:Bodies[$Call.id]) { $Row }) } }
                [pscustomobject]@{ id = $Call.id; status = 200; body = $Body }
            }
        }
    }

    It 'joins the blueprint, its principal, agents, permissions and last sign-in' {
        $Row = @((Invoke-List @{ tenantFilter = 'contoso.com' }).Body).Where({ $_.appId -eq 'own' })[0]
        $Row.status | Should -Be 'Enabled'
        $Row.agentCount | Should -Be 1
        $Row.sponsors | Should -Be 'Megan'
        $Row.credentialStatus | Should -Be 'Expired'
        @($Row.permissions).Count | Should -Be 2
        $Row.permissions.id | Should -Be @('role-1', 'scope-1')
        $Row.permissions.consentType | Should -Be @('AllPrincipals', 'Principal')
        $Row.permissionRisk | Should -Be 'High impact'
        $Row.lastSignInDateTime | Should -Be ([datetime]'2026-12-01T00:00:00Z').ToUniversalTime()
    }

    It 'lists a blueprint that only exists here as a service principal' {
        $Row = @((Invoke-List @{ tenantFilter = 'contoso.com' }).Body).Where({ $_.appId -eq 'ext' })[0]
        $Row.registeredHere | Should -BeFalse
        $Row.publishedBy | Should -Be 'Vendor Inc'
        $Row.status | Should -Be 'Disabled'
        $Row.sponsors | Should -Be 'No sponsor'
        $Row.credentialStatus | Should -Be 'Managed by publisher'
    }

    It 'fails instead of showing no sponsor when the sponsors cannot be read' {
        $script:FailId = 'sponsors|own'
        $Response = Invoke-List @{ tenantFilter = 'contoso.com' }
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
        $Response.Body.Results | Should -Match 'Insufficient privileges'
    }

    It 'reads the cache for AllTenants and stamps each tenant' {
        Mock Get-CIPPDbItem { [ordered]@{ 'a.com' = @([pscustomobject]@{ RowKey = 'AgentBlueprints-x'; Data = '{"id":"x","appId":"x","displayName":"X","registeredHere":true,"agents":[],"sponsors":[],"permissions":[]}' }); 'b.com' = @() } }
        $Body = @((Invoke-List @{ tenantFilter = 'AllTenants' }).Body)
        $Body.Count | Should -Be 1
        $Body[0].Tenant | Should -Be 'a.com'
        $Body[0].status | Should -Be 'Not in use'
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'returns <Status> for a cached read when the count row is <Case>' -ForEach @(
        @{ Case = 'missing'; Count = $null; Status = 'NotFound' }
        @{ Case = 'present'; Count = [pscustomobject]@{ DataCount = 0 }; Status = 'OK' }
    ) {
        Mock Get-CIPPDbItem { if ($CountsOnly) { if ($Count) { $Count } } else { [ordered]@{} } }
        (Invoke-List @{ tenantFilter = 'contoso.com'; UseReportDB = $true }).StatusCode | Should -Be ([System.Net.HttpStatusCode]$Status)
    }

    It 'refuses a request without a tenant' {
        (Invoke-List @{}).StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
    }
}
