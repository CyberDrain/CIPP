function Invoke-ExecJITAdminEnd {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.Role.ReadWrite

    .DESCRIPTION
        Ends a JIT admin early by starting its planned expiration now. A start that has not run yet is cancelled first.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter.value ?? $Request.Body.tenantFilter
    # User principal name of the JIT admin to end
    $UserPrincipalName = $Request.Body.userPrincipalName
    # Object id of the JIT admin to end
    $UserId = $Request.Body.id
    $UserLabel = $UserPrincipalName ?? $UserId

    if (-not $TenantFilter -or -not $UserLabel -or ($UserId -and -not (Test-IsGuid -String $UserId))) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = @('tenantFilter and a userPrincipalName or a valid id are required.') }
            })
    }

    try {
        $Tenant = @(Get-Tenants -TenantFilter $TenantFilter)
        if ($Tenant.Count -ne 1 -or -not $Tenant[0].customerId) {
            throw [System.ArgumentException]::new('Choose a single tenant to end a JIT Admin.')
        }
        # Tasks store the tenant as it was submitted, which can be a domain or the customer id
        $TenantNames = @($Tenant[0].defaultDomainName; $Tenant[0].initialDomainName; $Tenant[0].customerId).Where({ $_ })

        $User = try {
            New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/users/$([uri]::EscapeDataString($UserId ?? $UserPrincipalName))?`$select=id,userPrincipalName" -tenantid $TenantFilter
        } catch {
            if ($_.Exception.Message -notmatch 'does not exist') { throw }
            throw [System.Management.Automation.ItemNotFoundException]::new("The user $UserLabel was not found in this tenant, so nothing was changed. It may have already been deleted.")
        }
        if ($UserId -and $UserPrincipalName -and $User.userPrincipalName -ne $UserPrincipalName) {
            throw [System.ArgumentException]::new("The id and userPrincipalName do not belong to the same user, so nothing was changed.")
        }
        $UserLabel = $User.userPrincipalName
        $Identities = @($User.id; $User.userPrincipalName)

        $Table = Get-CIPPTable -TableName 'ScheduledTasks'
        $Tasks = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'ScheduledTask' and Command eq 'Set-CIPPUserJITAdmin' and TaskState ne 'Completed' and TaskState ne 'Failed'" -Property PartitionKey, RowKey, Name, Tenant, TaskState, Parameters
        $StartTasks = [System.Collections.Generic.List[object]]::new()
        $ExpiryTasks = [System.Collections.Generic.List[object]]::new()
        $RoleIds = [System.Collections.Generic.List[string]]::new()
        $InFlight = $false
        foreach ($Task in $Tasks) {
            if ($Task.Tenant -notin $TenantNames) { continue }
            $Parameters = try { $Task.Parameters | ConvertFrom-Json } catch { $null }
            if ($Parameters.User.UserPrincipalName -notin $Identities) { continue }
            if ($Task.TaskState -notin @('Planned', 'Failed - Planned')) { $InFlight = $true }
            if ($Parameters.Action -match '^Add') { $StartTasks.Add($Task) }
            elseif ($Parameters.Action -match '^(Remove|Disable|Delete)') { $ExpiryTasks.Add($Task) }
            foreach ($Role in $Parameters.Roles) { if ($Role) { $RoleIds.Add($Role) } }
        }

        # A start that is running would grant the roles after the expiration has already removed them
        if ($InFlight) {
            throw [System.ArgumentException]::new("CIPP is starting or ending the JIT Admin for $UserLabel right now, so nothing was changed. Try again in a few minutes.")
        }
        if ($ExpiryTasks.Count -eq 0) {
            throw [System.Management.Automation.ItemNotFoundException]::new("No pending JIT Admin expiration found for $UserLabel, so nothing was changed. It may have already ended.")
        }

        # Same rule as ListJITAdmin: a restricted caller only manages JIT admins whose roles are all in their allow-list
        $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
        if ($AllowedRoles.Restricted) {
            foreach ($Role in New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/users/$($User.id)/memberOf/microsoft.graph.directoryRole?`$select=roleTemplateId" -tenantid $TenantFilter) {
                if ($Role.roleTemplateId) { $RoleIds.Add($Role.roleTemplateId) }
            }
            if ($RoleIds.Where({ $AllowedRoles.AllowedRoleIds -notcontains $_ }).Count -gt 0) {
                throw [System.UnauthorizedAccessException]::new("You are not permitted to end the JIT Admin for $UserLabel, it holds roles outside your allowed roles.")
            }
        }

        $Results = [System.Collections.Generic.List[object]]::new()
        foreach ($Task in $StartTasks) {
            Remove-CIPPAzDataTableEntity -Force @Table -Entity @{ PartitionKey = $Task.PartitionKey; RowKey = $Task.RowKey }
            $Results.Add(@{ resultText = "Cancelled the scheduled start: $($Task.Name)"; state = 'success' })
        }
        $Failed = 0
        foreach ($Task in $ExpiryTasks) {
            $RunResult = try { [string](Add-CIPPScheduledTask -RowKey $Task.RowKey -RunNow -Headers $Headers) } catch { "Could not run task: $($_.Exception.Message)" }
            if ($RunResult -like 'Could not run task*') {
                $Failed++
                $Results.Add(@{ resultText = "$($Task.Name): $RunResult"; state = 'error' })
            } else {
                $Results.Add(@{ resultText = "Started the expiration: $($Task.Name)"; state = 'success' })
            }
        }
        $StatusCode = Get-CippBulkStatusCode -Total $ExpiryTasks.Count -Failed $Failed
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "End JIT Admin now for $($UserLabel): $($Results.resultText -join '; ')" -Sev ($Failed ? 'Error' : 'Info')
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
