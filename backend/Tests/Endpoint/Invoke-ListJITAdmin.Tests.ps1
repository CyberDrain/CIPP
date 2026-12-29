BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CIPPSchemaExtensions { }
    function Get-CIPPJITAdminAllowedRoles { param($Headers) }
    function Get-CIPPTenantLookup { }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ListJITAdmin.ps1' | Select-Object -First 1).FullName
}

Describe 'Invoke-ListJITAdmin' {
    It 'returns the planned expiration task id for each JIT admin, found by UPN or object id' {
        $Tenant = [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'cust-1' }
        Mock Get-CIPPTenantLookup { @{ 'contoso.com' = $Tenant; 'cust-1' = $Tenant } }
        Mock Get-CIPPSchemaExtensions { [pscustomobject]@{ id = 'ext_cippUser' } }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $false } }
        Mock Get-CIPPAzDataTableEntity {
            foreach ($Task in @(@('t-upn', 'contoso.com', 'jit@contoso.com', 'RemoveRoles'), @('t-id', 'cust-1', 'guest-id', 'DeleteUser'), @('t-start', 'contoso.com', 'other@contoso.com', 'AddRoles'))) {
                [pscustomobject]@{ RowKey = $Task[0]; Tenant = $Task[1]; Parameters = (@{ User = @{ UserPrincipalName = $Task[2] }; Action = $Task[3] } | ConvertTo-Json -Compress) }
            }
        }
        Mock New-GraphBulkRequest {
            if ($Requests[0].id -eq 'users') {
                @{ id = 'users'; body = @{ value = @(
                            @{ id = 'user-1'; userPrincipalName = 'jit@contoso.com' }
                            @{ id = 'guest-id'; userPrincipalName = 'guest_ext#EXT#@contoso.com' }
                            @{ id = 'user-3'; userPrincipalName = 'other@contoso.com' }
                        ) } }
            }
        }
        $Request = [pscustomobject]@{ Headers = @{}; Query = [pscustomobject]@{ TenantFilter = 'contoso.com' } }

        $Rows = (Invoke-ListJITAdmin -Request $Request -TriggerMetadata $null).Body.Results

        @($Rows).Count | Should -Be 3
        $Rows.Where({ $_.id -eq 'user-1' }).jitAdminEndTaskId | Should -Be 't-upn'
        $Rows.Where({ $_.id -eq 'guest-id' }).jitAdminEndTaskId | Should -Be 't-id'
        $Rows.Where({ $_.id -eq 'user-3' }).jitAdminEndTaskId | Should -BeNullOrEmpty
    }

    It 'returns the first planned expiration, and the latest failed one only when none is planned' {
        $Tenant = [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'cust-1' }
        Mock Get-CIPPTenantLookup { @{ 'contoso.com' = $Tenant; 'cust-1' = $Tenant } }
        Mock Get-CIPPSchemaExtensions { [pscustomobject]@{ id = 'ext_cippUser' } }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $false } }
        Mock Get-CIPPAzDataTableEntity {
            foreach ($Task in @(@('f-new', 'failed@contoso.com', 'Failed', '1000'), @('f-old', 'failed@contoso.com', 'Failed', '999'), @('p-later', 'user-2', 'Planned', '1000'), @('p-id', 'user-2', 'Planned', '999'), @('f-upn', 'both@contoso.com', 'Failed', '2000'), @('f-mix-old', 'mixed@contoso.com', 'Failed', '999'), @('f-mix-new', 'user-3', 'Failed', '1000'))) {
                [pscustomobject]@{ RowKey = $Task[0]; Tenant = 'contoso.com'; TaskState = $Task[2]; ScheduledTime = $Task[3]; Parameters = (@{ User = @{ UserPrincipalName = $Task[1] }; Action = 'RemoveGroups' } | ConvertTo-Json -Compress) }
            }
        }
        Mock New-GraphBulkRequest {
            if ($Requests[0].id -eq 'users') {
                @{ id = 'users'; body = @{ value = @(@{ id = 'user-1'; userPrincipalName = 'failed@contoso.com' }, @{ id = 'user-2'; userPrincipalName = 'both@contoso.com' }, @{ id = 'user-3'; userPrincipalName = 'mixed@contoso.com' }) } }
            }
        }
        $Request = [pscustomobject]@{ Headers = @{}; Query = [pscustomobject]@{ TenantFilter = 'contoso.com' } }

        $Rows = (Invoke-ListJITAdmin -Request $Request -TriggerMetadata $null).Body.Results

        $Rows.Where({ $_.id -eq 'user-1' }).jitAdminEndTaskId | Should -Be 'f-new'
        $Rows.Where({ $_.id -eq 'user-2' }).jitAdminEndTaskId | Should -Be 'p-id'
        $Rows.Where({ $_.id -eq 'user-3' }).jitAdminEndTaskId | Should -Be 'f-mix-new'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -like "*TaskState eq 'Failed')*" -and $Property -contains 'TaskState' -and $Property -contains 'ScheduledTime' }
    }
}
