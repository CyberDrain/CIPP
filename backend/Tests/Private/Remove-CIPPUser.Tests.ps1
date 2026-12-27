BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Remove-CIPPUser.ps1')

    function New-GraphPostRequest { param($uri, $tenant, $type) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
}

Describe 'Remove-CIPPUser' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-GraphPostRequest { }
    }

    It 'deletes a cloud-only user and logs Info' {
        Remove-CIPPUser -UserID 'u1' -Username 'ada@contoso.com' -TenantFilter 'contoso.com' |
            Should -Be "Successfully deleted user with ID: 'u1' and Username: 'ada@contoso.com'"
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -eq 'https://graph.microsoft.com/beta/users/u1' -and $type -eq 'DELETE' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'warns that a synced user comes back unless it is deleted in AD' {
        $Result = Remove-CIPPUser -UserID 'u1' -Username 'ada@contoso.com' -TenantFilter 'contoso.com' -OnPremisesSyncEnabled $true
        $Result | Should -BeLike 'Successfully deleted*synced from on-premises AD and the next sync restores it: delete it in AD or remove it from the sync scope*'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'throws the failure and logs Error' {
        Mock New-GraphPostRequest { throw 'Insufficient privileges to complete the operation.' }
        { Remove-CIPPUser -UserID 'u1' -TenantFilter 'contoso.com' } | Should -Throw "Failed to delete user with ID: 'u1'*Insufficient privileges*"
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }
}
