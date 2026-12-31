BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:SavedAppId = $env:ApplicationID

    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Add-CIPPServicePrincipalDirectoryRole.ps1')

    $script:Sp = '11111111-1111-1111-1111-111111111111'
    $script:ExoAdmin = '29232cdf-9323-42fd-ade2-1d097af3e4de'
    $script:Reader = '88d8e3e3-8f55-4a1e-953a-9b9898b8876b'

    function Set-GraphMocks {
        param($Assignments = @(), $AppId = 'app-1')
        $script:MockAssignments = $Assignments
        $script:MockAppId = $AppId
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*/servicePrincipals/*' } -MockWith { [pscustomobject]@{ id = $script:Sp; appId = $script:MockAppId; displayName = 'Contoso App' } }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*/roleDefinitions*' } -MockWith {
            [pscustomobject]@{ id = $script:ExoAdmin; displayName = 'Exchange Administrator' }
            [pscustomobject]@{ id = $script:Reader; displayName = 'Directory Readers' }
        }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*/roleAssignments*' } -MockWith { $script:MockAssignments }
        Mock New-GraphPOSTRequest
        Mock Write-LogMessage
    }
}

Describe 'Add-CIPPServicePrincipalDirectoryRole' {
    It 'assigns only roles not already held tenant-wide and logs each assignment' {
        Set-GraphMocks -Assignments @(
            [pscustomobject]@{ id = 'ra1'; roleDefinitionId = $script:Reader; directoryScopeId = '/' }
            [pscustomobject]@{ id = 'ra2'; roleDefinitionId = $script:ExoAdmin; directoryScopeId = '/administrativeUnits/au-1' }
        )

        $Results = @(Add-CIPPServicePrincipalDirectoryRole -TenantFilter 'contoso.onmicrosoft.com' -ServicePrincipalId $script:Sp -RoleDefinitionIds @($script:ExoAdmin, $script:Reader) -APIName 'Test')

        $Results.Count | Should -Be 2
        @($Results.state) | Should -Not -Contain 'error'
        $Results.resultText | Should -Contain 'Contoso App already holds Directory Readers'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $Parsed = $body | ConvertFrom-Json
            $tenantid -eq 'contoso.onmicrosoft.com' -and $Parsed.roleDefinitionId -eq $script:ExoAdmin -and $Parsed.directoryScopeId -eq '/'
        }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $API -eq 'Test' }
    }

    It 'reports a failed assignment and keeps going' {
        Set-GraphMocks
        Mock New-GraphPOSTRequest { if (($body | ConvertFrom-Json).roleDefinitionId -eq $script:ExoAdmin) { throw 'denied' } }

        $Results = @(Add-CIPPServicePrincipalDirectoryRole -TenantFilter 'contoso.onmicrosoft.com' -ServicePrincipalId $script:Sp -RoleDefinitionIds @($script:ExoAdmin, $script:Reader))

        @($Results.state) | Should -Be @('error', 'success')
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }

    It 'throws ArgumentException for a role the tenant does not have' {
        Set-GraphMocks
        { Add-CIPPServicePrincipalDirectoryRole -TenantFilter 'contoso.onmicrosoft.com' -ServicePrincipalId $script:Sp -RoleDefinitionIds @('55555555-5555-5555-5555-555555555555') } |
            Should -Throw -ExceptionType ([System.ArgumentException])
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'throws ArgumentException for the CIPP-SAM application' {
        Set-GraphMocks -AppId 'sam-app'
        $env:ApplicationID = 'sam-app'
        try {
            { Add-CIPPServicePrincipalDirectoryRole -TenantFilter 'contoso.onmicrosoft.com' -ServicePrincipalId $script:Sp -RoleDefinitionIds @($script:Reader) } |
                Should -Throw -ExceptionType ([System.ArgumentException])
        } finally {
            $env:ApplicationID = $script:SavedAppId
        }
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }
}
