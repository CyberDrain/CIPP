BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:SavedAppId = $env:ApplicationID

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
        [object]$ContentType
    }

    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Test-CippTemplateWriteAccess { param($PartitionKey, $RowKey) $true }
    function Test-CippPrivilegedUserRestricted { $false }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function New-GraphGetRequest { param($uri, $tenantid) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/PIM/Get-CIPPPrivilegedRoleTemplateIds.ps1')
    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Administration/Application Approval/Invoke-ExecAppApprovalTemplate.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $EndpointPath -Raw)))

    $script:GlobalAdmin = '62e90394-69f5-4237-9190-012177145e10'
    $script:ExoAdmin = '29232cdf-9323-42fd-ade2-1d097af3e4de'
    $script:Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech@contoso.com"}'))

    function New-SaveRequest {
        param([hashtable]$Body)
        $Merged = [ordered]@{ Action = 'Save'; TemplateName = 'Contoso App Template'; AppType = 'EnterpriseApp'; AppId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed'; AppName = 'Contoso App' }
        foreach ($Key in $Body.Keys) { $Merged[$Key] = $Body[$Key] }
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecAppApprovalTemplate' }
            Headers = @{ 'x-ms-client-principal' = $script:Principal }
            Query   = @{}
            Body    = [pscustomobject]$Merged
        }
    }
}

Describe 'Invoke-ExecAppApprovalTemplate directory roles' {
    BeforeEach {
        $script:Written = $null
        Mock Add-CIPPAzDataTableEntity { $script:Written = $Entity.JSON | ConvertFrom-Json }
        Mock New-GraphGetRequest {
            [pscustomobject]@{ id = $script:GlobalAdmin; isBuiltIn = $true }
            [pscustomobject]@{ id = $script:ExoAdmin; isBuiltIn = $true }
            [pscustomobject]@{ id = '77777777-7777-7777-7777-777777777777'; isBuiltIn = $false }
        }
        Mock Write-LogMessage
    }

    It 'saves built-in roles on an enterprise app template' {
        $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{ DirectoryRoles = @(@{ label = 'Exchange Administrator'; value = $script:ExoAdmin }) })

        $Response.StatusCode | Should -Be 200
        $script:Written.DirectoryRoles.value | Should -Be $script:ExoAdmin
    }

    It 'saves a privileged role for a caller with Identity.PrivilegedUser.ReadWrite' {
        $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{ DirectoryRoles = @(@{ label = 'Global Administrator'; value = $script:GlobalAdmin }) })

        $Response.StatusCode | Should -Be 200
        $script:Written.DirectoryRoles.value | Should -Be $script:GlobalAdmin
    }

    It 'refuses a privileged role for a caller without Identity.PrivilegedUser.ReadWrite' {
        Mock Test-CippPrivilegedUserRestricted { $true }

        $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{ DirectoryRoles = @(@{ label = 'Global Administrator'; value = $script:GlobalAdmin }) })

        $Response.StatusCode | Should -Be 403
        $Response.Body.Results | Should -Match 'Identity.PrivilegedUser.ReadWrite'
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'lets a restricted caller save a role that is not privileged' {
        Mock Test-CippPrivilegedUserRestricted { $true }

        $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{ DirectoryRoles = @(@{ label = 'Exchange Administrator'; value = $script:ExoAdmin }) })

        $Response.StatusCode | Should -Be 200
    }

    It 'refuses a role id that is <Case>' -ForEach @(
        @{ Case = 'not a GUID'; RoleId = 'Global Administrator' }
        @{ Case = 'a custom role'; RoleId = '77777777-7777-7777-7777-777777777777' }
        @{ Case = 'unknown'; RoleId = '55555555-5555-5555-5555-555555555555' }
    ) {
        $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{ DirectoryRoles = @(@{ label = 'Role'; value = $RoleId }) })

        $Response.StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'refuses roles on the CIPP-SAM application' {
        $env:ApplicationID = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed'
        try {
            $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{ DirectoryRoles = @(@{ label = 'Exchange Administrator'; value = $script:ExoAdmin }) })
        } finally {
            $env:ApplicationID = $script:SavedAppId
        }

        $Response.StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'drops roles from a <AppType> template, which matches the app by name' -ForEach @(
        @{ AppType = 'ApplicationManifest' }, @{ AppType = 'GalleryTemplate' }
    ) {
        Mock Test-CippPrivilegedUserRestricted { $true }

        $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{ AppType = $AppType; DirectoryRoles = @(@{ label = 'Global Administrator'; value = $script:GlobalAdmin }) })

        $Response.StatusCode | Should -Be 200
        $script:Written.PSObject.Properties.Name | Should -Not -Contain 'DirectoryRoles'
    }

    It 'saves a template without roles without reading Graph' {
        $Response = Invoke-ExecAppApprovalTemplate -Request (New-SaveRequest @{})

        $Response.StatusCode | Should -Be 200
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }
}
