# Pester tests for Invoke-ExecGroupMembershipProcessing.
# Pausing or resuming a dynamic group's rule is one PATCH of membershipRuleProcessingState; bad input is refused
# before any Graph call, and a Graph failure is logged and returned as an error status.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/Groups/Invoke-ExecGroupMembershipProcessing.ps1'

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body, $asApp) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Get-CippErrorStatusCode { param($ErrorRecord) [System.Net.HttpStatusCode]::InternalServerError }
    function Test-IsGuid { param([Parameter(Mandatory)][string]$String) [guid]::TryParse($String, [ref][guid]::Empty) }

    . $FunctionPath

    $script:GroupId = '11111111-1111-1111-1111-111111111111'
    function New-ProcessingRequest {
        param([hashtable]$Body = @{})
        $RequestBody = @{ tenantFilter = 'contoso.com'; ID = $script:GroupId; displayName = 'All Sales'; membershipRuleProcessingState = 'Paused' }
        foreach ($Key in $Body.Keys) { $RequestBody[$Key] = $Body[$Key] }
        [pscustomobject]@{ Body = [pscustomobject]$RequestBody; Headers = @{ 'x-ms-client-principal' = 'tech' }; Params = @{ CIPPEndpoint = 'ExecGroupMembershipProcessing' } }
    }
}

Describe 'Invoke-ExecGroupMembershipProcessing' {
    BeforeEach {
        Mock Write-LogMessage { }
        $script:Patch = $null
        $script:Uri = $null
        Mock New-GraphPOSTRequest { $script:Uri = $uri; $script:Patch = $body | ConvertFrom-Json -AsHashtable }
    }

    It 'returns 400 for <Case> without calling Graph' -ForEach @(
        @{ Case = 'a missing id'; Body = @{ ID = $null } }
        @{ Case = 'an id that is not a GUID'; Body = @{ ID = 'sales' } }
        @{ Case = 'an unknown processing state'; Body = @{ membershipRuleProcessingState = 'Off' } }
        @{ Case = 'a missing processing state'; Body = @{ membershipRuleProcessingState = $null } }
        @{ Case = 'All Tenants'; Body = @{ tenantFilter = 'AllTenants' } }
    ) {
        $Response = Invoke-ExecGroupMembershipProcessing -Request (New-ProcessingRequest -Body $Body)
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke New-GraphPOSTRequest -Times 0
    }

    It 'patches the group to <State> and logs it' -ForEach @(
        @{ State = 'Paused'; Verb = 'Paused' }
        @{ State = 'On'; Verb = 'Resumed' }
    ) {
        $Response = Invoke-ExecGroupMembershipProcessing -Request (New-ProcessingRequest -Body @{ membershipRuleProcessingState = $State })

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $Response.Body.Results | Should -Be "$Verb dynamic membership of group 'All Sales'"
        $script:Uri | Should -Be "https://graph.microsoft.com/beta/groups/$($script:GroupId)"
        $script:Patch.Keys | Should -Be @('membershipRuleProcessingState')
        $script:Patch.membershipRuleProcessingState | Should -Be $State
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' -and $tenantid -eq 'contoso.com' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $tenant -eq 'contoso.com' -and $headers.'x-ms-client-principal' -eq 'tech' }
    }

    It 'logs an error and returns 500 when Graph refuses' {
        Mock New-GraphPOSTRequest { throw 'Insufficient privileges' }

        $Response = Invoke-ExecGroupMembershipProcessing -Request (New-ProcessingRequest)

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
        $Response.Body.Results | Should -BeLike "Failed to set dynamic membership of group 'All Sales' to Paused:*"
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $headers.'x-ms-client-principal' -eq 'tech' -and $null -ne $LogData }
    }
}
