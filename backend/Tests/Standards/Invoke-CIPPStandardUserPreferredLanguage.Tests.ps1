# Pester tests for Invoke-CIPPStandardUserPreferredLanguage
#
# The user list comes from the cache, so it can hold a user that was deleted after the last refresh.
# The change for that user fails, and it used to stop the change for every user after it.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $StandardPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-CIPPStandardUserPreferredLanguage.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $StandardPath) { throw 'Could not locate Invoke-CIPPStandardUserPreferredLanguage.ps1 under Modules/' }

    function New-CIPPDbRequest { [CmdletBinding()] param($TenantFilter, $Type, $Fields) }
    function New-GraphPOSTRequest { [CmdletBinding()] param($uri, $tenantid, $body, $type, $AsApp, $ContentType) }
    function Set-CIPPDBCacheUsers { [CmdletBinding()] param($TenantFilter) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }

    . $StandardPath
}

Describe 'Invoke-CIPPStandardUserPreferredLanguage remediation' {
    BeforeEach {
        $script:changed = [System.Collections.Generic.List[string]]::new()
        $script:deleted = @()
        Mock New-CIPPDbRequest {
            foreach ($Name in 'first', 'second', 'third') {
                [pscustomobject]@{ userPrincipalName = "$Name@contoso.com"; preferredLanguage = 'en-US'; userType = 'Member'; onPremisesSyncEnabled = $null }
            }
        }
        Mock New-GraphPOSTRequest {
            $Upn = $uri -replace '^.*/users/', ''
            if ($Upn -in $script:deleted) { throw "Resource '$Upn' does not exist" }
            $script:changed.Add($Upn)
        }
        Mock Set-CIPPDBCacheUsers { }
        Mock Write-LogMessage { }

        $script:Settings = [pscustomobject]@{ remediate = $true; preferredLanguage = [pscustomobject]@{ value = 'da-DK' } }
    }

    It 'changes the users after a deleted one, names the failed user and refreshes the cache' {
        $script:deleted = @('first@contoso.com')

        Invoke-CIPPStandardUserPreferredLanguage -Tenant 'contoso.onmicrosoft.com' -Settings $script:Settings

        @($script:changed) | Should -Be @('second@contoso.com', 'third@contoso.com')
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like '*for first@contoso.com. Error: *does not exist' -and $LogData }
        Should -Invoke Set-CIPPDBCacheUsers -Times 1 -Exactly
    }

    It 'leaves the cache alone when no user could be changed' {
        $script:deleted = @('first@contoso.com', 'second@contoso.com', 'third@contoso.com')

        Invoke-CIPPStandardUserPreferredLanguage -Tenant 'contoso.onmicrosoft.com' -Settings $script:Settings

        Should -Invoke Write-LogMessage -Times 3 -Exactly -ParameterFilter { $sev -eq 'Error' }
        Should -Invoke Set-CIPPDBCacheUsers -Times 0 -Exactly
    }
}
