# A custom menu reaches only the roles it is assigned to; everyone else keeps the full menu.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [object]$StatusCode; [object]$Body }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity {
        param($TableName, $Filter)
        if (-not $TableName) { throw 'No table given' }
        if ($Filter -match "PartitionKey eq '(\w+)' and RowKey eq '([^']+)'") { return $script:Store["$($Matches[1])/$($Matches[2])"] }
    }
    function Add-CIPPAzDataTableEntity {
        param($TableName, $Entity, [switch]$Force)
        $script:Store["$($Entity.PartitionKey)/$($Entity.RowKey)"] = [pscustomobject]$Entity
    }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $tenant, $LogData) }
    function Get-NormalizedError { param($message) $message }
    function Get-CippException { param($Exception) $Exception }
    function Get-CIPPAccessRole { param($Request, $Headers) $script:Roles }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Test-CIPPHtmlIsEmpty.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPUserSettings.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Settings/Invoke-ExecCustomMenus.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/Users/Invoke-ListUserSettings.ps1')

    $Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"me@contoso.com"}'))
    function Send($Endpoint, $Body) {
        & $Endpoint -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'Test' }; Headers = @{ 'x-ms-client-principal' = $Principal }; Body = ($Body | ConvertTo-Json -Depth 10 | ConvertFrom-Json) })
    }
    $Menus = @(
        @{ name = 'Helpdesk'; roles = @('helpdesk'); autoAdd = $false; shown = @('/identity/administration/users'); known = @('/', '/identity/administration/users') }
        @{ name = 'Security'; roles = @('security', 'helpdesk'); autoAdd = $true; shown = @('/security/incidents/list-incidents'); known = @('/') }
        @{ name = 'Draft'; roles = @(); autoAdd = $true; shown = @('/'); known = @('/') }
    )
}

Describe 'Custom menus' {
    BeforeEach {
        $script:Store = @{}
        $script:Roles = @('readonly')
        $null = Send Invoke-ExecCustomMenus @{ menus = $Menus }
    }

    It 'gives a user without an assigned menu the full menu' {
        (Send Invoke-ListUserSettings @{}).Body.CustomMenu | Should -BeNullOrEmpty
    }

    It 'gives a user the first menu assigned to one of their roles' {
        $script:Roles = @('readonly', 'security')
        (Send Invoke-ListUserSettings @{}).Body.CustomMenu.name | Should -Be 'Security'
        $script:Roles = @('helpdesk', 'security')
        $Menu = (Send Invoke-ListUserSettings @{}).Body.CustomMenu
        $Menu.name | Should -Be 'Helpdesk'
        $Menu.autoAdd | Should -BeFalse
        $Menu.shown | Should -Be @('/identity/administration/users')
    }

    It 'does not tell users which roles a menu is assigned to' {
        $script:Roles = @('helpdesk')
        (Send Invoke-ListUserSettings @{}).Body.CustomMenu.PSObject.Properties.Name | Should -Not -Contain 'roles'
    }

    It 'keeps only in-app paths, once each, and drops a menu without a name' {
        $null = Send Invoke-ExecCustomMenus @{ menus = @(@{ name = 'Mixed'; roles = @('helpdesk'); shown = @(
                        '/tenant/baselines', '/tenant/baselines', 'https://example.com', '//example.com', 'javascript:alert(1)'
                    ); known = @('/tenant/baselines')
                }, @{ name = ' '; shown = @('/') }) }
        $Saved = (Send Invoke-ExecCustomMenus @{}).Body.Results
        $Saved.Count | Should -Be 1
        $Saved[0].shown | Should -Be @('/tenant/baselines')
        $Saved[0].autoAdd | Should -BeFalse
    }

    It 'lists every menu with its roles for the settings page' {
        (Send Invoke-ExecCustomMenus @{}).Body.Results.name | Should -Be @('Helpdesk', 'Security', 'Draft')
        (Send Invoke-ExecCustomMenus @{}).Body.Results[1].roles | Should -Be @('security', 'helpdesk')
    }
}
