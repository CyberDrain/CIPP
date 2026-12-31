# A guest's user principal name holds '#EXT#', which has to be escaped before it goes into a Graph address.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    foreach ($Name in 'Set-CIPPSignInState', 'Set-CIPPResetPassword', 'Revoke-CIPPSessions') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$Name.ps1")
    }

    function New-GraphGetRequest { param($uri, $tenantid, $noPagination) $script:Uris.Add($uri); [pscustomobject]@{ onPremisesSyncEnabled = $script:Synced } }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) $script:Uris.Add($uri) }
    function New-passwordString { 'Pw1' }
    function New-PwPushLink { param($Payload) }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $tenant, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
}

Describe 'User actions sent with a name' {
    BeforeEach { $script:Uris = [System.Collections.Generic.List[string]]::new() }

    It '<Command> (synced: <Synced>) escapes a guest name in every address and leaves an object id alone' -ForEach @(
        @{ Command = 'Set-CIPPSignInState'; Params = @{ AccountEnabled = $false }; Synced = $false; Calls = 2 }
        @{ Command = 'Set-CIPPResetPassword'; Params = @{}; Synced = $false; Calls = 2 }
        @{ Command = 'Set-CIPPResetPassword'; Params = @{}; Synced = $true; Calls = 2 }
        @{ Command = 'Revoke-CIPPSessions'; Params = @{}; Synced = $false; Calls = 1 }
    ) {
        $script:Synced = $Synced
        $null = & $Command -UserID 'alice_fabrikam.com#EXT#@contoso.onmicrosoft.com' -TenantFilter 'contoso.com' @Params
        $script:Uris | Should -HaveCount $Calls
        $script:Uris | Should -Match '/users/alice_fabrikam\.com%23EXT%23%40contoso\.onmicrosoft\.com($|[/?])'

        $script:Uris.Clear()
        $null = & $Command -UserID '11111111-2222-3333-4444-555555555555' -TenantFilter 'contoso.com' @Params
        $script:Uris | Should -Match '/users/11111111-2222-3333-4444-555555555555($|[/?])'
    }
}
