BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
    function New-GraphGETRequest { param($uri, $tenantid) }
    function New-GraphPostRequest { param($uri, $type, $tenantid, $body) }
    function Write-LogMessage { param($message, $tenant, $API, $sev, $LogData) }
    function Add-CIPPDelegatedPermission { param($RequiredResourceAccess, $ApplicationId, $Tenantfilter) }
    function Add-CIPPApplicationPermission { param($RequiredResourceAccess, $ApplicationId, $Tenantfilter) }
    function Add-CIPPServicePrincipalDirectoryRole { param($TenantFilter, $ServicePrincipalId, $RoleDefinitionIds, $Headers, $APIName) }

    . (Join-Path $RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Push-ExecAppApprovalTemplate.ps1')
}

Describe 'Push-ExecAppApprovalTemplate application manifest' {
    It 'does not send the app list sign-in activity columns to Graph' {
        $Template = @{
            AppType             = 'ApplicationManifest'
            AppName             = 'Contoso App'
            ApplicationManifest = @{
                displayName                  = 'Contoso App'
                signInAudience               = 'AzureADMyOrg'
                signInActivity               = 'Active'
                lastSignInDateTime           = '2026-11-24T18:55:09.624Z'
                daysSinceLastSignIn          = 1
                lastCredentialSignInDateTime = '2026-11-24T18:55:09.624Z'
                unusedCredentialCount        = 0
                credentialUse                = 'All used in 90 days'
            }
        }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 't1'; JSON = ($Template | ConvertTo-Json -Depth 10) } }
        Mock New-GraphGETRequest { @() }
        Mock New-GraphPostRequest { [pscustomobject]@{ appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' } }
        Mock Write-LogMessage {}

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1' }

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            if ($uri -notlike '*/applications') { return $false }
            $script:Sent = $body | ConvertFrom-Json
            $true
        }
        @($script:Sent.PSObject.Properties.Name | Sort-Object) | Should -Be @('displayName', 'signInAudience')
    }

    It 'tags the new service principal so it is listed under Enterprise applications' {
        $Template = @{ AppType = 'ApplicationManifest'; AppName = 'Contoso App'; ApplicationManifest = @{ displayName = 'Contoso App' } }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 't1'; JSON = ($Template | ConvertTo-Json -Depth 10) } }
        Mock New-GraphGETRequest { @() }
        Mock New-GraphPostRequest { [pscustomobject]@{ appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' } }
        Mock Write-LogMessage {}

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1' }

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like '*/servicePrincipals' -and $body -match '"tags":\s*\[\s*"WindowsAzureActiveDirectoryIntegratedApp"\s*\]'
        }
    }
}

Describe 'Push-ExecAppApprovalTemplate enterprise app directory roles' {
    BeforeEach {
        $script:Template = @{
            AppType        = 'EnterpriseApp'
            AppId          = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed'
            AppName        = 'Contoso App'
            DirectoryRoles = @(@{ label = 'Exchange Administrator'; value = '29232cdf-9323-42fd-ade2-1d097af3e4de' })
        }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 't1'; JSON = ($script:Template | ConvertTo-Json -Depth 10) } }
        Mock New-GraphPostRequest { [pscustomobject]@{ id = 'new-sp-id'; appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' } }
        Mock Add-CIPPServicePrincipalDirectoryRole
        Mock Add-CIPPApplicationPermission
        Mock Add-CIPPDelegatedPermission
        Mock Write-LogMessage {}
    }

    It 'assigns the roles to the service principal that already exists' {
        Mock New-GraphGETRequest { @([pscustomobject]@{ appId = 'other'; id = 'other-sp-id' }, [pscustomobject]@{ appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed'; id = 'existing-sp-id' }) }

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1'; AppId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' }

        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        Should -Invoke Add-CIPPServicePrincipalDirectoryRole -Times 1 -Exactly -ParameterFilter {
            $TenantFilter -eq 'a.com' -and $ServicePrincipalId -eq 'existing-sp-id' -and "$RoleDefinitionIds" -eq '29232cdf-9323-42fd-ade2-1d097af3e4de'
        }
    }

    It 'assigns the roles to the service principal it just created' {
        Mock New-GraphGETRequest { @() }

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1'; AppId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' }

        Should -Invoke Add-CIPPServicePrincipalDirectoryRole -Times 1 -Exactly -ParameterFilter { $ServicePrincipalId -eq 'new-sp-id' }
    }

    It 'targets the app the template was saved for, not the app id in the request' {
        Mock New-GraphGETRequest { @([pscustomobject]@{ appId = 'b5cf1f47-0000-0000-0000-000000000000'; id = 'posted-sp-id' }) }

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1'; AppId = 'b5cf1f47-0000-0000-0000-000000000000' }

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { ($body | ConvertFrom-Json).appId -eq 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' }
        Should -Invoke Add-CIPPServicePrincipalDirectoryRole -Times 1 -Exactly -ParameterFilter { $ServicePrincipalId -eq 'new-sp-id' }
    }

    It 'assigns no roles when the template has none' {
        $script:Template.Remove('DirectoryRoles')
        Mock New-GraphGETRequest { @() }

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1'; AppId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' }

        Should -Invoke Add-CIPPServicePrincipalDirectoryRole -Times 0 -Exactly
    }

    It 'never assigns roles stored on an application manifest template' {
        $script:Template = @{ AppType = 'ApplicationManifest'; AppName = 'Contoso App'; ApplicationManifest = @{ displayName = 'Contoso App' }; DirectoryRoles = $script:Template.DirectoryRoles }
        Mock New-GraphGETRequest { @() }
        Mock New-GraphPostRequest { [pscustomobject]@{ appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed'; id = 'new-sp-id' } }

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1' }

        Should -Invoke Add-CIPPServicePrincipalDirectoryRole -Times 0 -Exactly
    }
}
