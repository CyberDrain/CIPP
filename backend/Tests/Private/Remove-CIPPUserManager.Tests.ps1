BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Remove-CIPPUserManager.ps1')

    function New-GraphPOSTRequest { param($uri, $tenantid, $type) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
}

Describe 'Remove-CIPPUserManager' {
    BeforeEach { Mock Write-LogMessage { } }

    It 'deletes the manager reference' {
        Mock New-GraphPOSTRequest { }

        Remove-CIPPUserManager -UserID 'u1' -Username 'ada@contoso.com' -TenantFilter 'contoso.com' | Should -Be 'Removed the manager of ada@contoso.com'

        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $uri -eq 'https://graph.microsoft.com/v1.0/users/u1/manager/$ref' -and $type -eq 'DELETE' -and $tenantid -eq 'contoso.com'
        }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'returns a failed line for any other error' {
        Mock New-GraphPOSTRequest { throw 'Insufficient privileges to complete the operation.' }

        Remove-CIPPUserManager -UserID 'u1' -Username 'ada@contoso.com' -TenantFilter 'contoso.com' | Should -BeLike 'Failed to remove the manager of ada@contoso.com*Insufficient privileges*'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }
}
