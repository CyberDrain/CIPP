BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-GraphToken { param($tenantid, $scope, $AsApp, [switch]$UseCertificate) }
    function Get-SharePointAdminLink { param($Public, $TenantFilter) }
    function Get-CIPPTable { param($TableName) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) }
    function Get-CIPPAzDataTableEntity { param($Filter, $Property) }
    function Update-AzDataTableEntity { param([switch]$Force, $Entity) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-CIPPTokenPrewarm.ps1')

    $script:NoSp = 'Could not get token: invalid_client:AADSTS7000229: The client application x is missing service principal in the tenant y. Trace ID: 1'
    $script:Disabled = 'Could not get token: invalid_client:AADSTS500014: The service principal for resource https://outlook.office365.com is disabled. Trace ID: 2'
}

Describe 'Get-CIPPTokenPrewarm' {
    BeforeEach {
        $script:Stored = ''
        Mock Get-GraphToken {}
        Mock Get-SharePointAdminLink { [PSCustomObject]@{ AdminUrl = 'https://contoso-admin.sharepoint.com' } }
        Mock Get-CIPPTable { @{} }
        Mock ConvertTo-CIPPODataFilterValue { $Value }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ PartitionKey = 'Tenants'; RowKey = 'cid'; TokenAccessError = $script:Stored } }
        Mock Update-AzDataTableEntity {}
        Mock Write-LogMessage {}
    }

    It 'asks for each service token and records nothing for a healthy tenant' {
        $Access = Get-CIPPTokenPrewarm -TenantFilter 'contoso.com'

        $Access.Graph, $Access.Exchange, $Access.SharePoint | Should -Be @($true, $true, $true)
        Should -Invoke Get-GraphToken -Times 1 -Exactly -ParameterFilter { $scope -eq 'https://outlook.office365.com/.default' }
        Should -Invoke Get-GraphToken -Times 1 -Exactly -ParameterFilter { $scope -eq 'https://contoso-admin.sharepoint.com/.default' -and $UseCertificate }
        Should -Invoke Update-AzDataTableEntity -Times 0
        Should -Invoke Write-LogMessage -Times 0
    }

    It 'marks every service down and stops when the CIPP app is missing, logging the change once' {
        Mock Get-GraphToken { throw $script:NoSp }
        $Access = Get-CIPPTokenPrewarm -TenantFilter 'contoso.com'

        $Access.Graph, $Access.Exchange, $Access.SharePoint | Should -Be @($false, $false, $false)
        Should -Invoke Get-GraphToken -Times 1 -Exactly
        Should -Invoke Get-SharePointAdminLink -Times 0
        Should -Invoke Update-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'cid' -and $Entity.TokenAccessError -eq 'Graph AADSTS7000229' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'writes and logs nothing when the tenant is still failing the same way' {
        $script:Stored = 'Graph AADSTS7000229'
        Mock Get-GraphToken { throw $script:NoSp }
        $null = Get-CIPPTokenPrewarm -TenantFilter 'contoso.com'

        Should -Invoke Update-AzDataTableEntity -Times 0
        Should -Invoke Write-LogMessage -Times 0
    }

    It 'marks only Exchange down when its service principal is disabled' {
        Mock Get-GraphToken { throw $script:Disabled } -ParameterFilter { $scope -eq 'https://outlook.office365.com/.default' }
        $Access = Get-CIPPTokenPrewarm -TenantFilter 'contoso.com'

        $Access.Graph, $Access.Exchange, $Access.SharePoint | Should -Be @($true, $false, $true)
        Should -Invoke Update-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.TokenAccessError -eq 'Exchange AADSTS500014' }
    }

    It 'marks a service down when Conditional Access blocks its token' {
        Mock Get-GraphToken { throw 'Could not get token: invalid_grant:AADSTS53003: Access has been blocked by Conditional Access policies. Trace ID: 3' }
        $Access = Get-CIPPTokenPrewarm -TenantFilter 'contoso.com'

        $Access.Graph, $Access.Exchange, $Access.SharePoint | Should -Be @($false, $false, $false)
        Should -Invoke Update-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.TokenAccessError -eq 'Graph AADSTS53003' }
    }

    It 'leaves a service usable when its token fails for a reason an admin cannot fix in the tenant' {
        Mock Get-GraphToken { throw 'Could not get token: invalid_client:AADSTS7000222: The provided client secret keys are expired.' }
        $Access = Get-CIPPTokenPrewarm -TenantFilter 'contoso.com'

        $Access.Graph, $Access.Exchange, $Access.SharePoint | Should -Be @($true, $true, $true)
        Should -Invoke Write-LogMessage -Times 0
    }

    It 'clears the stored failure and logs once when access comes back' {
        $script:Stored = 'Graph AADSTS7000229'
        $null = Get-CIPPTokenPrewarm -TenantFilter 'contoso.com'

        Should -Invoke Update-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.TokenAccessError -eq '' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
    }

    It 'still returns the result when the tenant row cannot be read' {
        Mock Get-CIPPAzDataTableEntity { throw 'table unavailable' }
        Mock Get-GraphToken { throw $script:NoSp }

        (Get-CIPPTokenPrewarm -TenantFilter 'contoso.com').Graph | Should -BeFalse
    }
}
