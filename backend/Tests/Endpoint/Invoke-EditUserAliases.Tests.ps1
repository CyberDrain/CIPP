BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $UseSystemMailbox) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')

    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/Users/Invoke-EditUserAliases.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $EndpointPath -Raw)))
}

Describe 'Invoke-EditUserAliases' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
        Mock New-ExoRequest { [pscustomobject]@{ DisplayName = 'User'; EmailAddresses = @('SMTP:user@contoso.com', 'smtp:old@contoso.com') } } -ParameterFilter { $cmdlet -eq 'Get-Mailbox' }
    }

    $Changes = @(
        @{ Change = 'AddedAliases'; Value = 'new@contoso.com'; Message = 'Success. Added new aliases to user.' }
        @{ Change = 'RemovedAliases'; Value = 'old@contoso.com'; Message = 'Success. Removed specified aliases from user.' }
        @{ Change = 'MakePrimary'; Value = 'old@contoso.com'; Message = 'Success. Set new primary address.' }
    )

    It 'reports only the failure when Exchange refuses <Change>' -ForEach $Changes {
        Mock New-ExoRequest { throw 'address is already being used' } -ParameterFilter { $cmdlet -eq 'Set-Mailbox' }
        $Request = [pscustomobject]@{ Params = @{ CIPPEndpoint = 'EditUserAliases' }; Headers = @{}; Body = [pscustomobject]@{ id = 'user'; tenantFilter = 'contoso.com'; $Change = $Value } }
        $Response = Invoke-EditUserAliases -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -Be 'Failed to manage aliases: address is already being used'
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $Sev -eq 'Info' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }

    It 'reports and logs <Change> once Exchange accepted it' -ForEach $Changes {
        $Request = [pscustomobject]@{ Params = @{ CIPPEndpoint = 'EditUserAliases' }; Headers = @{}; Body = [pscustomobject]@{ id = 'user'; tenantFilter = 'contoso.com'; $Change = $Value } }
        $Response = Invoke-EditUserAliases -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Be $Message
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Set-Mailbox' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'refuses to make an address primary that Exchange does not have on the mailbox' {
        $Request = [pscustomobject]@{ Params = @{ CIPPEndpoint = 'EditUserAliases' }; Headers = @{}; Body = [pscustomobject]@{ id = 'user'; tenantFilter = 'contoso.com'; MakePrimary = 'other@contoso.com' } }
        $Response = Invoke-EditUserAliases -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -eq 'Set-Mailbox' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }
}
