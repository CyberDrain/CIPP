BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $AsApp, $NoAuthCheck, [switch]$Stream) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CIPPBackupTask.ps1')
}

Describe 'New-CIPPBackupTask users' {
    BeforeEach {
        Mock New-GraphGetRequest {
            @(
                [pscustomobject][ordered]@{ id = '1'; displayName = 'Adele'; mail = 'adele@contoso.com'; onPremisesSyncEnabled = $true; createdDateTime = '2024-01-01'; city = $null; passwordProfile = @{ x = 1 }; assignedPlans = @(); usageLocation = 'AU' }
                [pscustomobject][ordered]@{ id = '2'; displayName = 'Megan'; externalUserState = 'Accepted'; identities = @(); city = 'Perth'; securityIdentifier = 'S-1' }
            )
        }
    }

    It 'drops excluded properties, keeps the rest in order including nulls' {
        $Users = @(New-CIPPBackupTask -Task 'users' -TenantFilter 'contoso.onmicrosoft.com')
        $Users.Count | Should -Be 2
        $Users[0].PSObject.Properties.Name -join ',' | Should -Be 'id,displayName,city,usageLocation'
        $Users[0].PSObject.Properties['city'].Value | Should -BeNullOrEmpty
        $Users[1].PSObject.Properties.Name -join ',' | Should -Be 'id,displayName,city'
        Should -Invoke New-GraphGetRequest -Times 1 -ParameterFilter { $uri -eq 'https://graph.microsoft.com/beta/users?$top=999' -and $Stream }
    }
}

Describe 'New-CIPPBackupTask alerts' {
    BeforeAll {
        function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
        function Get-Tenants { [pscustomobject]@{ customerId = 'contoso-id'; defaultDomainName = 'contoso.com'; initialDomainName = 'contoso.onmicrosoft.com' } }
        function Get-CIPPAzDataTableEntity {
            param($TableName, $Filter)
            foreach ($Tenant in 'contoso.com', 'contoso.onmicrosoft.com', 'contoso-id', 'fabrikam.com') {
                if ($TableName -eq 'WebhookRules') {
                    [pscustomobject]@{ RowKey = $Tenant; Tenants = "[{`"value`":`"other.com`"},{`"value`":`"$Tenant`"}]" }
                } else {
                    [pscustomobject]@{ RowKey = $Tenant; Tenant = $Tenant; command = 'Get-CIPPAlertMFAAdmins' }
                }
            }
        }
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantPartitionKey.ps1')
    }

    It 'captures the <Task> stored under any domain or the customerId of the tenant, and no other tenant''s' -ForEach @(
        @{ Task = 'CippWebhookAlerts' }
        @{ Task = 'CippScriptedAlerts' }
    ) {
        (New-CIPPBackupTask -Task $Task -TenantFilter 'contoso.com').RowKey | Should -Be @('contoso.com', 'contoso.onmicrosoft.com', 'contoso-id')
    }
}
