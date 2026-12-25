BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Get-CippApiClient { param($AppId) }
    function Test-CIPPAccessUserRole { param($User) $User }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPJITAdminAllowedRoles.ps1')

    $AppId = '0b1c2d3e-4f50-4617-8293-a4b5c6d7e8f9'
    $TemplateId = '3c1d2e4f-5a6b-4c7d-8e9f-0a1b2c3d4e5f'
    $ApiHeaders = @{ 'x-ms-client-principal-idp' = 'aad'; 'x-ms-client-principal-name' = $AppId }
}

Describe 'Get-CIPPJITAdminAllowedRoles for API clients' {
    BeforeEach {
        Mock Get-CippApiClient { }
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like "*CustomRoles*") { [pscustomobject]@{ AllowedRolesTemplate = $TemplateId } }
            elseif ($Filter -like "*JITRoleTemplate*") { [pscustomobject]@{ JSON = '{"roles":["729827e3-9c14-49f7-bb1b-9608f156bbb8"]}' } }
        }
    }

    It 'restricts an API client whose custom role carries a JIT role template' {
        Mock Get-CippApiClient { [pscustomobject]@{ Role = 'helpdesk' } }

        $Result = Get-CIPPJITAdminAllowedRoles -Headers $ApiHeaders

        $Result.Restricted | Should -BeTrue
        $Result.AllowedRoleIds | Should -Be @('729827e3-9c14-49f7-bb1b-9608f156bbb8')
        Should -Invoke Get-CippApiClient -Times 1 -Exactly -ParameterFilter { $AppId -eq '0b1c2d3e-4f50-4617-8293-a4b5c6d7e8f9' }
    }

    It 'leaves an API client with a base admin role unrestricted' {
        Mock Get-CippApiClient { [pscustomobject]@{ Role = 'admin' } }

        (Get-CIPPJITAdminAllowedRoles -Headers $ApiHeaders).Restricted | Should -BeFalse
    }

    It 'still reads the user principal for a signed-in user' {
        $Principal = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech@contoso.com","userRoles":["helpdesk"]}'))

        $Result = Get-CIPPJITAdminAllowedRoles -Headers @{ 'x-ms-client-principal' = $Principal }

        $Result.Restricted | Should -BeTrue
        Should -Invoke Get-CippApiClient -Times 0 -Exactly
    }
}
