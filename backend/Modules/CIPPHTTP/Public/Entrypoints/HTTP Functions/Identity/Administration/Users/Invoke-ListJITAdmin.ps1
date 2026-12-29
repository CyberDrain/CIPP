function Invoke-ListJITAdmin {
    <#
    .FUNCTIONALITY
        Entrypoint,TenantGroup
    .ROLE
        Identity.Role.Read

    .DESCRIPTION
        List Just-in-time admin users for a tenant or all tenants.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)


    $Schema = Get-CIPPSchemaExtensions | Where-Object { $_.id -match '_cippUser' } | Select-Object -First 1
    $TenantFilter = $Request.Query.TenantFilter

    # Resolve which directory roles the caller may see. When restricted, a JIT admin is only shown if
    # every directory role it currently holds is within the caller's allow-list (strict subset). JIT
    # admins with no resolvable roles (e.g. scheduled-but-not-yet-active, or stale cache) are shown.
    $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Request.Headers
    $FilterJITAdmin = {
        param($RoleTemplateIds)
        if (-not $AllowedRoles.Restricted) { return $true }
        $Ids = @($RoleTemplateIds | Where-Object { $_ })
        if ($Ids.Count -eq 0) { return $true }
        return @($Ids | Where-Object { $AllowedRoles.AllowedRoleIds -notcontains $_ }).Count -eq 0
    }

    # Expiration task per tenant and JIT admin, so the page can end one early (ExecJITAdminEnd): the first planned one,
    # else the latest failed one. An older failed one may belong to an earlier JIT admin for the same person
    $TenantLookup = Get-CIPPTenantLookup
    $EndTasks = @{}
    $TaskTable = Get-CIPPTable -TableName 'ScheduledTasks'
    $Tasks = Get-CIPPAzDataTableEntity @TaskTable -Filter "PartitionKey eq 'ScheduledTask' and Command eq 'Set-CIPPUserJITAdmin' and (TaskState eq 'Planned' or TaskState eq 'Failed - Planned' or TaskState eq 'Failed')" -Property PartitionKey, RowKey, Tenant, Parameters, TaskState, ScheduledTime
    foreach ($Task in $Tasks | Sort-Object -Property { $_.TaskState -eq 'Failed' }, { $_.TaskState -eq 'Failed' ? - [int64]$_.ScheduledTime : [int64]$_.ScheduledTime }) {
        $Parameters = try { $Task.Parameters | ConvertFrom-Json } catch { $null }
        if ($Parameters.Action -match '^(Remove|Disable|Delete)' -and $TenantLookup["$($Task.Tenant)"]) {
            $Key = "$($TenantLookup["$($Task.Tenant)"].customerId)|$($Parameters.User.UserPrincipalName)"
            $EndTasks[$Key] ??= @{ Rank = $EndTasks.Count; RowKey = $Task.RowKey }
        }
    }
    $GetEndTaskId = {
        param($Tenant, $User)
        # A task stores the user as UPN or object id
        $CustomerId = $TenantLookup[$Tenant].customerId
        ($EndTasks["$CustomerId|$($User.userPrincipalName)"], $EndTasks["$CustomerId|$($User.id)"] | Where-Object { $_ } | Sort-Object -Property { $_.Rank } | Select-Object -First 1).RowKey
    }

    if ($TenantFilter -ne 'AllTenants') {
        # Single tenant logic
        $BulkRequests = [System.Collections.Generic.List[object]]::new()
        $BulkRequests.Add(@{
                id     = 'users'
                method = 'GET'
                url    = "users?`$count=true&`$select=id,accountEnabled,displayName,userPrincipalName,$($Schema.id)&`$filter=$($Schema.id)/jitAdminEnabled eq true or $($Schema.id)/jitAdminEnabled eq false&`$top=999"
            })

        $BulkResults = New-GraphBulkRequest -tenantid $TenantFilter -Requests $BulkRequests
        $Users = ($BulkResults | Where-Object { $_.id -eq 'users' }).body.value | Where-Object { $_.id }

        $BulkRequests.Clear()
        foreach ($User in $Users) {
            # memberOf (groups + roles) for display
            $BulkRequests.Add(@{
                    id     = $User.id
                    method = 'GET'
                    url    = "users/$($User.id)/memberOf?`$select=id,displayName"
                })
            # directory roles with roleTemplateId, used for allow-list filtering
            $BulkRequests.Add(@{
                    id     = "role_$($User.id)"
                    method = 'GET'
                    url    = "users/$($User.id)/memberOf/microsoft.graph.directoryRole?`$select=id,displayName,roleTemplateId"
                })
        }
        $RoleResults = New-GraphBulkRequest -tenantid $TenantFilter -Requests @($BulkRequests)
        # Write-Information ($RoleResults | ConvertTo-Json -Depth 10 )
        $Results = $Users | ForEach-Object {
            $MemberOf = ($RoleResults | Where-Object -Property id -EQ $_.id).body.value | Select-Object displayName, id
            $DirectoryRoles = ($RoleResults | Where-Object -Property id -EQ "role_$($_.id)").body.value | Select-Object displayName, id, roleTemplateId
            if ((& $FilterJITAdmin ($DirectoryRoles.roleTemplateId))) {
                [PSCustomObject]@{
                    id                 = $_.id
                    displayName        = $_.displayName
                    userPrincipalName  = $_.userPrincipalName
                    accountEnabled     = $_.accountEnabled
                    jitAdminEnabled    = $_.($Schema.id).jitAdminEnabled
                    jitAdminExpiration = $_.($Schema.id).jitAdminExpiration
                    jitAdminStartDate  = $_.($Schema.id).jitAdminStartDate
                    jitAdminReason     = $_.($Schema.id).jitAdminReason
                    jitAdminCreatedBy  = $_.($Schema.id).jitAdminCreatedBy
                    jitAdminEndTaskId  = & $GetEndTaskId $TenantFilter $_
                    memberOf           = $MemberOf
                }
            }
        }

        # Write-Information ($Results | ConvertTo-Json -Depth 10)
        $Metadata = [PSCustomObject]@{Method = 'BulkRequest' }
    } else {
        # AllTenants logic
        $Results = [System.Collections.Generic.List[object]]::new()
        $Metadata = @{}
        $Table = Get-CIPPTable -TableName CacheJITAdmin
        $PartitionKey = 'JITAdminUser'
        $Filter = "PartitionKey eq '$PartitionKey'"
        $Rows = Get-CIPPAzDataTableEntity @Table -filter $Filter | Where-Object -Property Timestamp -GT (Get-Date).AddMinutes(-60)

        $QueueReference = '{0}-{1}' -f $TenantFilter, $PartitionKey # $TenantFilter is 'AllTenants'
        Write-Information "QueueReference: $QueueReference"
        $RunningQueue = Get-CIPPQueueData -Reference $QueueReference | Where-Object { $_.Status -notmatch 'Completed' -and $_.Status -notmatch 'Failed' }

        if ($RunningQueue) {
            $Metadata = [PSCustomObject]@{
                QueueMessage = 'Still loading JIT Admin data for all tenants. Please check back in a few more minutes.'
                QueueId      = $RunningQueue.RowKey
            }
        } elseif (!$Rows -and !$RunningQueue) {
            $TenantList = Get-Tenants -IncludeErrors
            $Queue = New-CippQueueEntry -Name 'JIT Admin List - All Tenants' -Link '/identity/administration/jit-admin?tenantFilter=AllTenants' -Reference $QueueReference -TotalTasks ($TenantList | Measure-Object).Count

            $Metadata = [PSCustomObject]@{
                QueueMessage = 'Loading JIT Admin data for all tenants. Please check back in a few minutes.'
                QueueId      = $Queue.RowKey
            }
            $InputObject = [PSCustomObject]@{
                OrchestratorName = 'JITAdminOrchestrator'
                QueueFunction    = @{
                    FunctionName = 'GetTenants'
                    QueueId      = $Queue.RowKey
                    TenantParams = @{
                        IncludeErrors = $true
                    }
                    DurableName  = 'ExecJITAdminListAllTenants'
                }
                SkipLog          = $true
            }
            Start-CIPPOrchestrator -InputObject $InputObject
        } else {
            $Metadata = [PSCustomObject]@{
                QueueId = $RunningQueue.RowKey ?? $null
            }
            # There is data in the cache, so we will use that
            Write-Information "Found $($Rows.Count) rows in the cache"
            foreach ($row in ($Rows | Select-CippAllowedTenantData -TenantProperty 'Tenant')) {
                $UserObject = $row.JITAdminUser | ConvertFrom-Json
                if (-not (& $FilterJITAdmin ($UserObject.roleTemplateIds))) {
                    continue
                }
                $Results.Add(
                    [PSCustomObject]@{
                        Tenant             = $row.Tenant
                        id                 = $UserObject.id
                        displayName        = $UserObject.displayName
                        userPrincipalName  = $UserObject.userPrincipalName
                        accountEnabled     = $UserObject.accountEnabled
                        jitAdminEnabled    = $UserObject.jitAdminEnabled
                        jitAdminExpiration = $UserObject.jitAdminExpiration
                        jitAdminStartDate  = $UserObject.jitAdminStartDate
                        jitAdminReason     = $UserObject.jitAdminReason
                        jitAdminCreatedBy  = $UserObject.jitAdminCreatedBy
                        jitAdminEndTaskId  = & $GetEndTaskId $row.Tenant $UserObject
                        memberOf           = $UserObject.memberOf
                    }
                )
            }
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @{
                Results  = @($Results)
                Metadata = $Metadata
            }
        })
}
