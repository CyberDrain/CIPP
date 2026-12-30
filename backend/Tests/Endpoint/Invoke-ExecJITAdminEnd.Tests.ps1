BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CIPPTenantLookup { }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function Get-CIPPJITAdminAllowedRoles { param($Headers) }
    function Add-CIPPScheduledTask { param($RowKey, [switch]$RunNow, $Headers) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-IsGuid.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecJITAdminEnd.ps1' | Select-Object -First 1).FullName

    $script:GlobalAdmin = '62e90394-69f5-4237-9190-012177145e10'
    $script:HelpdeskAdmin = '729827e3-9c14-49f7-bb1b-9608f156bbb8'
    $script:UserId = 'aaaaaaaa-0000-0000-0000-000000000001'
    $script:CustomerId = 'f1a2b3c4-0000-0000-0000-000000000001'
    $script:TaskId = 'bbbbbbbb-0000-0000-0000-000000000001'
    function New-Task {
        param($Command = 'Set-CIPPUserJITAdmin', $Action = 'RemoveRoles', $Tenant = 'contoso.com', $TaskState = 'Planned', $Roles = @($script:HelpdeskAdmin))
        [pscustomobject]@{
            PartitionKey  = 'ScheduledTask'
            RowKey        = $script:TaskId
            Command       = $Command
            Tenant        = $Tenant
            TaskState     = $TaskState
            ScheduledTime = '999'
            Parameters    = (@{ User = @{ UserPrincipalName = 'jit@contoso.com' }; Roles = @($Roles); Action = $Action } | ConvertTo-Json -Compress)
        }
    }
    # The JIT admin's enable task, as ExecJITAdmin stores it; it pairs with the expiration (ScheduledTime 999) through the end time
    function New-EnableTask {
        param($Expiration = '1970-01-01T00:16:39+00:00', $TaskState = 'Planned')
        [pscustomobject]@{
            PartitionKey = 'ScheduledTask'
            RowKey       = [guid]::NewGuid().ToString()
            Tenant       = 'contoso.com'
            TaskState    = $TaskState
            Parameters   = (@{ User = @{ UserPrincipalName = 'jit@contoso.com' }; Action = 'AddRoles'; Expiration = $Expiration } | ConvertTo-Json -Compress)
        }
    }
    function New-Request {
        param($Body = @{ tenantFilter = 'contoso.com'; RowKey = $script:TaskId })
        [pscustomobject]@{ Params = [pscustomobject]@{ CIPPEndpoint = 'ExecJITAdminEnd' }; Headers = @{}; Body = [pscustomobject]$Body }
    }
}

Describe 'Invoke-ExecJITAdminEnd' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[string]]::new()
        $script:EnableTasks = @(New-EnableTask -TaskState 'Completed')
        $Tenant = [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = $script:CustomerId }
        $script:Lookup = @{ 'contoso.com' = $Tenant; $script:CustomerId = $Tenant; 'fabrikam.com' = [pscustomobject]@{ defaultDomainName = 'fabrikam.com'; customerId = 'other' } }
        Mock Add-CIPPScheduledTask { $script:Calls.Add("run:$RowKey"); 'Task scheduled to run now' }
        Mock Write-LogMessage { }
        Mock Get-CIPPTenantLookup { $script:Lookup }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $false } }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = $script:UserId; userPrincipalName = 'jit@contoso.com' } } -ParameterFilter { $uri -notlike '*directoryRole*' }
        Mock New-GraphGetRequest { } -ParameterFilter { $uri -like '*directoryRole*' }
        Mock Get-CIPPAzDataTableEntity { New-Task }
        Mock Get-CIPPAzDataTableEntity { $script:EnableTasks } -ParameterFilter { $Filter -like "*Name eq 'JIT Admin (enable): jit@contoso.com'*" }
    }

    It 'starts the expiration of a JIT admin that has started' {
        $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:Calls | Should -Be @("run:$script:TaskId")
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'ends an active JIT admin while another one for the same user waits to start' {
        $script:EnableTasks = @(
            New-EnableTask -TaskState 'Completed'
            New-EnableTask -Expiration '1970-01-01T00:30:00+00:00' -TaskState 'Planned'
        )
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 200
        $script:Calls | Should -Be @("run:$script:TaskId")
    }

    It 'matches a task stored under the customer id' {
        Mock Get-CIPPAzDataTableEntity { New-Task -Tenant $script:CustomerId }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 200
    }

    It 'changes nothing before the start has run, with <_>' -ForEach @('no other JIT admin', 'another JIT admin active') {
        $script:EnableTasks = @(
            New-EnableTask -TaskState 'Planned'
            if ($_ -eq 'another JIT admin active') { New-EnableTask -Expiration '1970-01-01T00:10:00+00:00' -TaskState 'Completed' }
        )
        $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results[0] | Should -BeLike '*has not started yet*'
        $script:Calls.Count | Should -Be 0
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Warning' }
    }

    Context 'a failed expiration' {
        BeforeEach {
            $script:Others = @()
            Mock Get-CIPPAzDataTableEntity { New-Task -TaskState 'Failed' } -ParameterFilter { $Filter -like '*RowKey eq*' -and $Property -contains 'ScheduledTime' }
            Mock Get-CIPPAzDataTableEntity { New-Task -TaskState 'Failed'; $script:Others } -ParameterFilter { $Filter -like "*Command eq 'Set-CIPPUserJITAdmin' and TaskState ne 'Completed'" -and $Property -contains 'ScheduledTime' -and $Property -contains 'TaskState' }
            function New-Other {
                param($User = 'jit@contoso.com', $TaskState = 'Planned', $Time = '1000', $Action = 'RemoveRoles', $Tenant = 'contoso.com')
                $Task = New-Task -TaskState $TaskState -Action $Action -Tenant $Tenant
                $Task.RowKey = 'other'; $Task.ScheduledTime = $Time; $Task.Parameters = $Task.Parameters -replace 'jit@contoso.com', $User
                $Task
            }
        }

        It 'is started again when it is the latest one for that person' {
            $script:Others = @((New-Other -Action 'AddRoles'), (New-Other -Tenant 'fabrikam.com'), (New-Other -User 'other@contoso.com'), (New-Other -TaskState 'Failed' -Time '998'))
            (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 200
            $script:Calls | Should -Be @("run:$script:TaskId")
        }

        It 'is refused when another one is <TaskState>, stored by <User>' -TestCases @(
            @{ TaskState = 'Planned'; Time = '998'; User = 'jit@contoso.com' }
            @{ TaskState = 'Running'; Time = '998'; User = 'aaaaaaaa-0000-0000-0000-000000000001' }
            @{ TaskState = 'Failed'; Time = '1000'; User = 'aaaaaaaa-0000-0000-0000-000000000001' }
        ) {
            param($TaskState, $Time, $User)
            $script:Others = @(New-Other -User $User -TaskState $TaskState -Time $Time -Tenant $script:CustomerId)
            $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results[0] | Should -BeLike 'A newer expiration*'
            $script:Calls.Count | Should -Be 0
        }
    }

    It 'refuses a task id that is not a JIT admin expiration' {
        foreach ($Task in @((New-Task -Command 'Set-CIPPUserJITAdmin' -Action 'AddRoles'), (New-Task -Command 'Remove-CIPPUser'), (New-Task -TaskState 'Running'), (New-Task -TaskState 'Completed'))) {
            Mock Get-CIPPAzDataTableEntity { $Task }.GetNewClosure()
            (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 404
        }
        Mock Get-CIPPAzDataTableEntity { }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 404
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a task from another tenant than the one the caller selected' {
        Mock Get-CIPPAzDataTableEntity { New-Task -Tenant 'fabrikam.com' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 400
        $script:Calls.Count | Should -Be 0
    }

    It 'requires a tenant and a task id' {
        (Invoke-ExecJITAdminEnd -Request (New-Request -Body @{ tenantFilter = 'contoso.com'; RowKey = "x' or 'a' eq 'a" }) -TriggerMetadata $null).StatusCode | Should -Be 400
        (Invoke-ExecJITAdminEnd -Request (New-Request -Body @{ RowKey = $script:TaskId }) -TriggerMetadata $null).StatusCode | Should -Be 400
    }

    It 'refuses a restricted caller when a scheduled role is outside their allow-list' {
        Mock Get-CIPPAzDataTableEntity { New-Task -Roles $script:GlobalAdmin }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 403
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a restricted caller when the account already holds a role outside their allow-list' {
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        Mock New-GraphGetRequest { [pscustomobject]@{ roleTemplateId = $script:GlobalAdmin } } -ParameterFilter { $uri -like '*directoryRole*' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 403
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a restricted caller when the role lookup fails' {
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        Mock New-GraphGetRequest { throw 'Graph unavailable' } -ParameterFilter { $uri -like '*directoryRole*' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 500
        $script:Calls.Count | Should -Be 0
    }

    It 'lets a restricted caller end a JIT admin whose roles are all allowed' {
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Restricted = $true; AllowedRoleIds = @($script:HelpdeskAdmin) } }
        Mock New-GraphGetRequest { [pscustomobject]@{ roleTemplateId = $script:HelpdeskAdmin } } -ParameterFilter { $uri -like '*directoryRole*' }
        (Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 200
        $script:Calls | Should -Be @("run:$script:TaskId")
    }

    It 'reports an expiration that could not be started as an error' {
        Mock Add-CIPPScheduledTask { 'Could not run task: table unavailable' }
        $Response = Invoke-ExecJITAdminEnd -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 500
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Error' }
    }
}
