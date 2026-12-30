function Invoke-ExecJITAdminEnd {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.Role.ReadWrite

    .DESCRIPTION
        Ends a JIT admin early by starting its planned expiration now, or starts an expiration that failed again. Refused while the JIT admin has not started yet.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter.value ?? $Request.Body.tenantFilter
    # Id of the JIT admin's scheduled expiration task, as returned by ListJITAdmin
    $TaskId = $Request.Body.RowKey
    $UserLabel = $TaskId

    if (-not $TenantFilter -or -not (Test-IsGuid -String $TaskId)) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = @('tenantFilter and the id of the JIT Admin expiration task are required.') }
            })
    }

    try {
        $Table = Get-CIPPTable -TableName 'ScheduledTasks'
        $Task = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'ScheduledTask' and RowKey eq '$TaskId'" -Property PartitionKey, RowKey, Command, Tenant, TaskState, ScheduledTime, Parameters
        $Parameters = try { $Task.Parameters | ConvertFrom-Json } catch { $null }
        if ($Task.Command -ne 'Set-CIPPUserJITAdmin' -or $Parameters.Action -notmatch '^(Remove|Disable|Delete)' -or $Task.TaskState -notin @('Planned', 'Failed - Planned', 'Failed')) {
            throw [System.Management.Automation.ItemNotFoundException]::new('No pending JIT Admin expiration found, so nothing was changed. It may have already ended or be running right now.')
        }
        $UserLabel = $Parameters.User.UserPrincipalName

        $TenantLookup = Get-CIPPTenantLookup
        if (-not $TenantLookup["$TenantFilter"] -or $TenantLookup["$($Task.Tenant)"].customerId -ne $TenantLookup["$TenantFilter"].customerId) {
            throw [System.ArgumentException]::new("The JIT Admin expiration does not belong to tenant $TenantFilter, so nothing was changed.")
        }

        # Ending before the start has run would let the start grant the roles afterwards with nothing left to remove them.
        # Check this grant's own enable task (same user and end time): the user can hold other JIT admins at the same time.
        $EnableTasks = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'ScheduledTask' and Name eq 'JIT Admin (enable): $($UserLabel -replace "'", "''")'" -Property PartitionKey, RowKey, Tenant, TaskState, Parameters
        foreach ($EnableTask in $EnableTasks) {
            if ($EnableTask.TaskState -notin @('Planned', 'Failed - Planned', 'Pending', 'Running')) { continue }
            $EnableParameters = try { $EnableTask.Parameters | ConvertFrom-Json } catch { $null }
            $EnableEnd = try { ([datetimeoffset]$EnableParameters.Expiration).ToUnixTimeSeconds() } catch { $null }
            if ($TenantLookup["$($EnableTask.Tenant)"].customerId -eq $TenantLookup["$TenantFilter"].customerId -and $EnableEnd -eq [int64]$Task.ScheduledTime) {
                throw [System.ArgumentException]::new("The JIT Admin for $UserLabel has not started yet, so nothing was changed.")
            }
        }
        $User = New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/users/$([uri]::EscapeDataString($UserLabel))?`$select=id,userPrincipalName" -tenantid $TenantFilter

        # A failed expiration of an earlier JIT admin would mark the current one as ended and leave its access in place
        if ($Task.TaskState -eq 'Failed') {
            foreach ($OtherTask in Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'ScheduledTask' and Command eq 'Set-CIPPUserJITAdmin' and TaskState ne 'Completed'" -Property PartitionKey, RowKey, Tenant, TaskState, ScheduledTime, Parameters) {
                if ($OtherTask.RowKey -eq $TaskId -or ($OtherTask.TaskState -eq 'Failed' -and [int64]$OtherTask.ScheduledTime -le [int64]$Task.ScheduledTime)) { continue }
                $Other = try { $OtherTask.Parameters | ConvertFrom-Json } catch { $null }
                if ($Other.Action -match '^(Remove|Disable|Delete)' -and $Other.User.UserPrincipalName -in @($UserLabel, $User.id, $User.userPrincipalName) -and $TenantLookup["$($OtherTask.Tenant)"].customerId -eq $TenantLookup["$TenantFilter"].customerId) {
                    throw [System.ArgumentException]::new("A newer expiration for the JIT Admin $UserLabel exists, so this failed one was not started again. Refresh the list and try again.")
                }
            }
        }

        # Same rule as ListJITAdmin: a restricted caller only manages JIT admins whose roles are all in their allow-list
        $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
        if ($AllowedRoles.Restricted) {
            $RoleIds = @($Parameters.Roles)
            foreach ($Role in New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/users/$($User.id)/memberOf/microsoft.graph.directoryRole?`$select=roleTemplateId" -tenantid $TenantFilter) {
                if ($Role.roleTemplateId) { $RoleIds += $Role.roleTemplateId }
            }
            if ($RoleIds.Where({ $_ -and $AllowedRoles.AllowedRoleIds -notcontains $_ }).Count -gt 0) {
                throw [System.UnauthorizedAccessException]::new("You are not permitted to end the JIT Admin for $UserLabel, it holds roles outside your allowed roles.")
            }
        }

        $RunResult = [string](Add-CIPPScheduledTask -RowKey $TaskId -RunNow -Headers $Headers)
        if ($RunResult -like 'Could not run task*') { throw $RunResult }
        $Results = @("Started the expiration for the JIT Admin $UserLabel.")
        $StatusCode = [HttpStatusCode]::OK
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "End JIT Admin now for $($UserLabel): started the expiration" -Sev 'Info'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Results = @($StatusCode -lt 500 ? $_.Exception.Message : "Failed to end JIT Admin for $UserLabel early: $($ErrorMessage.NormalizedError)")
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Results[0] -Sev ($StatusCode -lt 500 ? 'Warning' : 'Error') -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = @($Results) }
        })
}
