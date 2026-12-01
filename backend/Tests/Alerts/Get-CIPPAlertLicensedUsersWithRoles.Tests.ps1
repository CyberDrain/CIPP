# Licensed users with roles alert: only admins holding at least one license that is not in the ExcludedLicenses
# table alert. Alert-only exclusions count as excluded too.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }
    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($Context, $Filter) }
    function Get-CippException { param($Exception) }
    function Write-LogMessage { param($message, $API, $tenant, $sev, $LogData) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }

    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertLicensedUsersWithRoles.ps1')

    $script:SkuP1 = '078d2b04-f1bd-4111-bbd4-b4b1b354cef4'
    $script:SkuFabric = 'a403ebcc-fae0-4ca2-8c8c-7a907fd6c235'
    $script:SkuE3 = '05e9a617-0261-4cee-bb44-138d3ef5d965'

    function New-TestUser {
        param($Upn, [string[]]$SkuIds)
        [PSCustomObject]@{
            userPrincipalName = $Upn
            displayName       = $Upn
            assignedLicenses  = @($SkuIds | ForEach-Object { [PSCustomObject]@{ skuId = $_ } })
        }
    }
}

Describe 'Get-CIPPAlertLicensedUsersWithRoles' {
    BeforeEach {
        $script:Users = @(
            New-TestUser -Upn 'excluded-only@contoso.com' -SkuIds @($script:SkuP1, $script:SkuFabric)
            New-TestUser -Upn 'mixed@contoso.com' -SkuIds @($script:SkuP1, $script:SkuE3)
            New-TestUser -Upn 'user@contoso.com' -SkuIds @($script:SkuE3)
            New-TestUser -Upn 'unlicensed-admin@contoso.com' -SkuIds @()
            [PSCustomObject]@{ userPrincipalName = 'null-licenses-admin@contoso.com'; displayName = 'Null'; assignedLicenses = $null }
            [PSCustomObject]@{ userPrincipalName = 'no-licenses-property-admin@contoso.com'; displayName = 'Missing' }
        )
        $script:Roles = @(
            [PSCustomObject]@{
                displayName = 'Global Administrator'
                members     = @(
                    [PSCustomObject]@{ userPrincipalName = 'excluded-only@contoso.com' }
                    [PSCustomObject]@{ userPrincipalName = 'MIXED@contoso.com' }
                    [PSCustomObject]@{ userPrincipalName = 'unlicensed-admin@contoso.com' }
                    [PSCustomObject]@{ userPrincipalName = 'null-licenses-admin@contoso.com' }
                    [PSCustomObject]@{ userPrincipalName = 'no-licenses-property-admin@contoso.com' }
                    [PSCustomObject]@{ id = 'sp1'; displayName = 'Some app' }
                )
            }
        )
        $script:Excluded = @(
            [PSCustomObject]@{ PartitionKey = 'License'; RowKey = $script:SkuP1; GUID = $script:SkuP1; ExcludedEverywhere = $true }
            [PSCustomObject]@{ PartitionKey = 'License'; RowKey = $script:SkuFabric; GUID = $script:SkuFabric; ExcludedEverywhere = $false }
        )

        Mock New-GraphGetRequest { $script:Users } -ParameterFilter { $uri -like '*/users?*' }
        Mock New-GraphGetRequest { $script:Roles } -ParameterFilter { $uri -like '*/directoryRoles?*' }
        Mock Get-CIPPTable { @{ Context = 'ctx' } }
        Mock Get-CIPPAzDataTableEntity { $script:Excluded }
        Mock Get-CippException { [PSCustomObject]@{ NormalizedError = 'table unavailable' } }
        Mock Write-LogMessage { }
        Mock Write-AlertTrace { }
    }

    It 'logs and skips the run when the excluded licenses cannot be read' {
        Mock Get-CIPPAzDataTableEntity { Write-Error 'table unavailable' }

        Get-CIPPAlertLicensedUsersWithRoles -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }

    It 'ignores an admin whose only licenses are excluded, including alert-only exclusions' {
        Get-CIPPAlertLicensedUsersWithRoles -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            @($data).Count -eq 1 -and $data.userPrincipalName -eq 'mixed@contoso.com'
        }
    }

    It 'reads only the License partition of the ExcludedLicenses table' {
        Get-CIPPAlertLicensedUsersWithRoles -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Get-CIPPTable -Times 1 -Exactly -ParameterFilter { $TableName -eq 'ExcludedLicenses' }
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq 'License'" }
    }

    It 'alerts on every licensed admin when no licenses are excluded' {
        $script:Excluded = @()

        Get-CIPPAlertLicensedUsersWithRoles -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            @($data).Count -eq 2 -and
            ($data.userPrincipalName -contains 'excluded-only@contoso.com') -and
            ($data.userPrincipalName -contains 'mixed@contoso.com')
        }
    }

    It 'matches excluded SKU ids regardless of case' {
        $script:Excluded = @(
            [PSCustomObject]@{ PartitionKey = 'License'; RowKey = 'x'; GUID = $script:SkuP1.ToUpper(); ExcludedEverywhere = $true }
            [PSCustomObject]@{ PartitionKey = 'License'; RowKey = 'y'; GUID = $script:SkuFabric.ToUpper(); ExcludedEverywhere = $true }
        )

        Get-CIPPAlertLicensedUsersWithRoles -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            @($data).Count -eq 1 -and $data.userPrincipalName -eq 'mixed@contoso.com'
        }
    }

    It 'sends no data when every admin holds only excluded licenses' {
        $script:Excluded = @(
            [PSCustomObject]@{ PartitionKey = 'License'; RowKey = $script:SkuP1; GUID = $script:SkuP1 }
            [PSCustomObject]@{ PartitionKey = 'License'; RowKey = $script:SkuFabric; GUID = $script:SkuFabric }
            [PSCustomObject]@{ PartitionKey = 'License'; RowKey = $script:SkuE3; GUID = $script:SkuE3 }
        )

        Get-CIPPAlertLicensedUsersWithRoles -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { @($data | Where-Object { $_ }).Count -eq 0 }
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly -ParameterFilter { $uri -like '*/directoryRoles?*' }
    }
}
