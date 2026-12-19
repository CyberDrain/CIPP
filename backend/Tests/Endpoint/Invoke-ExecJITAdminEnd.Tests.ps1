BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-Tenants { param($TenantFilter) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function Get-CIPPJITAdminAllowedRoles { param($Headers) }
    function Add-CIPPScheduledTask { param($RowKey, [switch]$RunNow, $Headers) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-IsGuid.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippBulkStatusCode.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecJITAdminEnd.ps1' | Select-Object -First 1).FullName

    $script:GlobalAdmin = '62e90394-69f5-4237-9190-012177145e10'
    $script:HelpdeskAdmin = '729827e3-9c14-49f7-bb1b-9608f156bbb8'
    $script:UserId = 'aaaaaaaa-0000-0000-0000-000000000001'
    $script:CustomerId = 'f1a2b3c4-0000-0000-0000-000000000001'
    function New-Task {
        param($RowKey, $Action, $User = 'jit@contoso.com', $Tenant = 'contoso.com', $TaskState = 'Planned', $Roles = @($script:HelpdeskAdmin))
        [pscustomobject]@{
            PartitionKey = 'ScheduledTask'
            RowKey       = $RowKey
            Name         = "JIT Admin ($Action): $User"
            Tenant       = $Tenant
            TaskState    = $TaskState
            Parameters   = (@{ User = @{ UserPrincipalName = $User }; Roles = @($Roles); Action = $Action } | ConvertTo-Json -Compress)
        }
    }
    function New-Request {
        param($Body = @{ tenantFilter = 'contoso.com'; userPrincipalName = 'jit@contoso.com'; id = $script:UserId })
        [pscustomobject]@{ Params = [pscustomobject]@{ CIPPEndpoint = 'ExecJITAdminEnd' }; Headers = @{}; Body = [pscustomobject]$Body }
    }
}

Describe 'Invoke-ExecJITAdminEnd' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[string]]::new()
        Mock Add-CIPPScheduledTask { $script:Calls.Add("run:$RowKey"); 'Task scheduled to run now' }
        Mock Remove-CIPPAzDataTableEntity { $script:Calls.Add("remove:$($Entity.RowKey)") }
        Mock Write-LogMessage { }
        Mock Get-Tenants { [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = $script:CustomerId } }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $false } }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = $script:UserId; userPrincipalName = 'jit@contoso.com' } } -ParameterFilter { $uri -notlike '*directoryRole*' }
        Mock New-GraphGetRequest { } -ParameterFilter { $uri -like '*directoryRole*' }
    }

    It 'starts only the matching expiration' {
        Mock Get-CIPPAzDataTableEntity {
            (New-Task -RowKey 'expire' -Action 'RemoveRoles'),
            (New-Task -RowKey 'other-user' -Action 'RemoveRoles' -User 'someone@contoso.com'),
            (New-Task -RowKey 'other-tenant' -Action 'RemoveRoles' -Tenant 'fabrikam.com')
        }
        $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:Calls | Should -Be @('run:expire')
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'matches a JIT admin stored by object id and a tenant stored by customer id' {
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'expire' -Action 'DisableUser' -User $script:UserId -Tenant $script:CustomerId }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 200
        $script:Calls | Should -Be @('run:expire')
    }

    It 'cancels a pending start before starting the expiration' {
        Mock Get-CIPPAzDataTableEntity { (New-Task -RowKey 'expire' -Action 'DeleteUser'), (New-Task -RowKey 'start' -Action 'AddRoles' -TaskState 'Failed - Planned') }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 200
        $script:Calls | Should -Be @('remove:start', 'run:expire')
    }

    It 'changes nothing while a start is running' {
        Mock Get-CIPPAzDataTableEntity { (New-Task -RowKey 'start' -Action 'AddRoles' -TaskState 'Running'), (New-Task -RowKey 'expire' -Action 'RemoveRoles') }
        $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results[0] | Should -BeLike '*right now*'
        $script:Calls.Count | Should -Be 0
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'changes nothing when there is no pending expiration' {
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'start' -Action 'AddRoles' }
        $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 404
        $Response.Body.Results[0] | Should -BeLike 'No pending JIT Admin expiration found*'
        $script:Calls.Count | Should -Be 0
    }

    It 'reports a user that no longer exists as not found' {
        Mock New-GraphGetRequest { throw "Resource 'jit@contoso.com' does not exist or one of its queried reference-property objects are not present." } -ParameterFilter { $uri -notlike '*directoryRole*' }
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'expire' -Action 'RemoveRoles' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 404
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses an id and userPrincipalName that belong to different users' {
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'expire' -Action 'RemoveRoles' }
        $Request = New-Request -Body @{ tenantFilter = 'contoso.com'; userPrincipalName = 'someone@contoso.com'; id = $script:UserId }
        (Invoke-ExecJITAdminEnd -Request $Request -TriggerMetadata $null).StatusCode | Should -Be 400
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a tenant selection that is not one tenant' {
        Mock Get-Tenants { }
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'expire' -Action 'RemoveRoles' -Tenant 'AllTenants' }
        $Request = New-Request -Body @{ tenantFilter = 'AllTenants'; userPrincipalName = 'jit@contoso.com' }
        (Invoke-ExecJITAdminEnd -Request $Request -TriggerMetadata $null).StatusCode | Should -Be 400
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a restricted caller when a scheduled role is outside their allow-list' {
        Mock Get-CIPPAzDataTableEntity { (New-Task -RowKey 'start' -Action 'AddRoles' -Roles $script:GlobalAdmin), (New-Task -RowKey 'expire' -Action 'RemoveRoles' -Roles $script:GlobalAdmin) }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 403
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a restricted caller when the account already holds a role outside their allow-list' {
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'expire' -Action 'DeleteUser' }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        Mock New-GraphGetRequest { [pscustomobject]@{ roleTemplateId = $script:GlobalAdmin } } -ParameterFilter { $uri -like '*directoryRole*' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 403
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a restricted caller when the role lookup fails' {
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'expire' -Action 'DeleteUser' }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        Mock New-GraphGetRequest { throw 'Graph unavailable' } -ParameterFilter { $uri -like '*directoryRole*' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 500
        $script:Calls.Count | Should -Be 0
    }

    It 'lets a restricted caller end a JIT admin whose roles are all allowed' {
        Mock Get-CIPPAzDataTableEntity { New-Task -RowKey 'expire' -Action 'RemoveRoles' }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        Mock New-GraphGetRequest { [pscustomobject]@{ roleTemplateId = $script:HelpdeskAdmin } } -ParameterFilter { $uri -like '*directoryRole*' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 200
        $script:Calls | Should -Be @('run:expire')
    }

    It 'keeps every result when one of several expirations cannot be started' {
        Mock Get-CIPPAzDataTableEntity { (New-Task -RowKey 'start' -Action 'AddRoles'), (New-Task -RowKey 'expire1' -Action 'RemoveRoles'), (New-Task -RowKey 'expire2' -Action 'DisableUser') }
        Mock Add-CIPPScheduledTask { 'Could not run task: table unavailable' } -ParameterFilter { $RowKey -eq 'expire1' }
        Mock Add-CIPPScheduledTask { throw 'queue unavailable' } -ParameterFilter { $RowKey -eq 'expire2' }
        $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results.state | Should -Be @('success', 'error', 'error')
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Error' }
    }
}
