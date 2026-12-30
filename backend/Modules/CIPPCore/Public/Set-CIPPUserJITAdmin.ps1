function Set-CIPPUserJITAdmin {
    <#
    .SYNOPSIS
    Just-in-time admin management

    .DESCRIPTION
    Just-in-time admin management for CIPP. This function can create users, add roles, remove roles, delete, or disable a user.

    .FUNCTIONALITY
    Internal

    .PARAMETER TenantFilter
    Tenant to manage for JIT admin

    .PARAMETER User
    User object to manage JIT admin roles, required property UserPrincipalName - If user is being created we also require FirstName and LastName. Optional UsageLocation (ISO 3166-1 alpha-2 country code) can be provided for user creation.

    .PARAMETER Roles
    List of Role GUIDs to add or remove

    .PARAMETER Groups
    List of Group GUIDs to add or remove

    .PARAMETER Action
    Action to perform: Create, AddRoles, RemoveRoles, DeleteUser, DisableUser

    .PARAMETER Expiration
    DateTime for expiration

    .PARAMETER Reason
    Reason for JIT admin assignment. Defaults to 'No reason provided' as due to backwards compatibility this is not a mandatory field.

    .PARAMETER Headers
    Headers to include in logging

    .EXAMPLE
    Set-CIPPUserJITAdmin -TenantFilter 'contoso.onmicrosoft.com' -Headers@{UserPrincipalName = 'jit@contoso.onmicrosoft.com'} -Roles @('62e90394-69f5-4237-9190-012177145e10') -Action 'AddRoles' -Expiration (Get-Date).AddDays(1) -Reason 'Emergency access'

    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [Parameter(Mandatory = $true)]
        [hashtable]$User,
        [string[]]$Roles,
        [string[]]$Groups,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Create', 'AddRoles', 'AddGroups', 'AddRolesAndGroups', 'RemoveRoles', 'RemoveGroups', 'RemoveRolesAndGroups', 'DeleteUser', 'DisableUser')]
        [string]$Action,
        [datetime]$Expiration,
        [datetime]$StartDate,
        [string]$Reason = 'No reason provided',
        $Headers,
        [string]$APIName = 'Set-CIPPUserJITAdmin',
        [string]$ApprovalRequestId
    )

    # Role and group ids are placed in Graph URL paths, so only GUIDs are accepted.
    $InvalidIds = @($Roles; $Groups).Where({ $_ -and -not (Test-IsGuid -String $_) })
    if ($InvalidIds.Count -gt 0) {
        throw "Blocked JIT Admin $Action for $($User.UserPrincipalName): '$($InvalidIds -join "', '")' is not a valid id"
    }

    # Its expiration task has already run by then, so nothing would remove the access again.
    if ($Action -like 'Add*' -and $Expiration -and $Expiration.ToUniversalTime() -le [datetime]::UtcNow) {
        $Message = "JIT Admin $Action for $($User.UserPrincipalName) was not run: the access window ended $($Expiration.ToUniversalTime().ToString('u'))"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Warning'
        throw $Message
    }

    # The caller's JIT Role Template applies here too, so scheduling this command cannot get round the check in ExecJITAdmin.
    if ($Headers -and $Action -in @('AddRoles', 'AddGroups', 'AddRolesAndGroups')) {
        $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
        if ($AllowedRoles.Restricted) {
            $Forbidden = @(
                @($Roles).Where({ $_ -and $AllowedRoles.AllowedRoleIds -notcontains $_ })
                # Members of a role-assignable group hold its roles; a group that cannot be checked is refused.
                if ($Groups) { try { Get-CIPPRoleAssignableGroupId -GroupId $Groups -TenantFilter $TenantFilter } catch { $Groups } }
            )
            if ($Forbidden.Count -gt 0) {
                $Message = "Blocked JIT Admin $Action for $($User.UserPrincipalName): the caller's role may not assign $($Forbidden -join ', ')"
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Warning'
                throw [System.UnauthorizedAccessException]::new($Message)
            }
        }
    }

    if ($Action -in @('AddRoles', 'AddGroups', 'AddRolesAndGroups') -and (Get-CIPPJITAdminApprovalRequirement -Roles $Roles -TenantFilter $TenantFilter)) {
        $ApprovalTable = Get-CIPPTable -TableName 'JITAdminRequests'
        $ParsedId = [guid]::Empty
        $Approval = if ([guid]::TryParse($ApprovalRequestId, [ref]$ParsedId)) {
            Get-CIPPAzDataTableEntity @ApprovalTable -Filter "PartitionKey eq 'JITAdminRequest' and RowKey eq '$ParsedId'"
        }
        $Covered = $Approval.State -eq 'Completed' -and $Approval.Tenant -eq $TenantFilter -and $Approval.TargetUser -eq $User.UserPrincipalName -and
            @($Roles).Where({ $_ -and $_ -notin @($Approval.RoleIds | ConvertFrom-Json) }).Count -eq 0 -and
            @($Groups).Where({ $_ -and $_ -notin @($Approval.GroupIds | ConvertFrom-Json) }).Count -eq 0
        if (-not $Covered) {
            $Message = "Blocked JIT Admin elevation of $($User.UserPrincipalName): no approved JIT Admin request covers it"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
            throw $Message
        }
    }

    if ($PSCmdlet.ShouldProcess("User: $($User.UserPrincipalName)", "Action: $Action")) {
        if ($Action -ne 'Create') {
            $UserObj = New-GraphGetRequest -Uri "https://graph.microsoft.com/beta/users/$($User.UserPrincipalName)" -tenantid $TenantFilter
        }

        if ($Action -match '^(Add|Remove)') {
            # A refused role or group does not stop the others. The refusals are thrown together at the end, so the task is listed as failed.
            $Failures = [System.Collections.Generic.List[string]]::new()
            $IsRemoval = $Action -like 'Remove*'
            $Verb = $IsRemoval ? 'remove' : 'add'
            $Targets = @(
                if ($Action -like '*Roles*') { foreach ($Id in $Roles) { if ($Id) { @{ Type = 'role'; Id = $Id; Path = "directoryRoles(roleTemplateId='$Id')" } } } }
                if ($Action -like '*Groups') { foreach ($Id in $Groups) { if ($Id) { @{ Type = 'group'; Id = $Id; Path = "groups/$Id" } } } }
            )
            foreach ($Target in $Targets) {
                try {
                    if ($IsRemoval) {
                        $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/$($Target.Path)/members/$($UserObj.id)/`$ref" -tenantid $TenantFilter
                    } else {
                        if ($Target.Type -eq 'role') {
                            # Activate the directory role if not already active
                            try {
                                $null = New-GraphPOSTRequest -uri 'https://graph.microsoft.com/beta/directoryRoles' -tenantid $TenantFilter -body (@{ roleTemplateId = $Target.Id } | ConvertTo-Json)
                            } catch {}
                        }
                        $Json = ConvertTo-Json -InputObject @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($UserObj.id)" }
                        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/$($Target.Path)/members/`$ref" -tenantid $TenantFilter -body $Json
                    }
                } catch {
                    $Refusal = $_.Exception.Message
                    if ($Refusal -match ($IsRemoval ? 'does not exist or one of its queried' : 'already a member')) { continue }
                    # Graph refuses any change to some groups, such as mail-enabled ones, also when there is nothing to change.
                    $IsMember = try {
                        $MemberOf = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users/$($UserObj.id)/memberOf" -tenantid $TenantFilter
                        $Target.Id -in @($MemberOf.id) + @($MemberOf.roleTemplateId)
                    } catch { $IsRemoval }
                    if ($IsMember -eq $IsRemoval) { $Failures.Add("Failed to $Verb $($Target.Type) $($Target.Id): $Refusal") }
                }
            }

            if (-not $IsRemoval) {
                if ($Action -like '*Roles*') {
                    try {
                        $UserEnabled = (New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users/$($UserObj.id)?`$select=accountEnabled" -tenantid $TenantFilter).accountEnabled
                        if (-not $UserEnabled) {
                            $null = New-GraphPOSTRequest -type PATCH -uri "https://graph.microsoft.com/beta/users/$($UserObj.id)" -tenantid $TenantFilter -body (@{ accountEnabled = $true } | ConvertTo-Json)
                        }
                    } catch {
                        $Failures.Add("Failed to enable the account: $($_.Exception.Message)")
                    }
                }
                $CreatedBy = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Enabled -Expiration $Expiration -StartDate $StartDate -Reason $Reason -CreatedBy $CreatedBy | Out-Null
            }

            if ($Failures.Count -gt 0) {
                $Message = "JIT Admin $Action for user $($UserObj.displayName) ($($UserObj.userPrincipalName)) did not complete: $($Failures -join '; ')"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Error' -LogData @{
                    UserPrincipalName = $UserObj.userPrincipalName
                    UserId            = $UserObj.id
                    Action            = $Action
                    Roles             = $Roles
                    Groups            = $Groups
                    Reason            = $Reason
                }
                throw $Message
            }

            # Only reached when nothing is left to remove, so the JIT Admin status never disappears while access remains.
            if ($IsRemoval) { Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Clear | Out-Null }
        }

        switch ($Action) {
            'Create' {
                $Password = New-passwordString
                $Schema = Get-CIPPSchemaExtensions | Where-Object { $_.id -match '_cippUser' } | Select-Object -First 1

                $Body = @{
                    givenName         = $User.FirstName
                    surname           = $User.LastName
                    accountEnabled    = $true
                    displayName       = $User.FirstName + ' ' + $User.LastName
                    userPrincipalName = $User.UserPrincipalName
                    mailNickname      = $User.UserPrincipalName.Split('@')[0]
                    passwordProfile   = @{
                        forceChangePasswordNextSignIn        = $true
                        forceChangePasswordNextSignInWithMfa = $false
                        password                             = $Password
                    }
                    "$($Schema.id)"   = @{
                        jitAdminEnabled    = $false
                        jitAdminExpiration = $Expiration.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
                        jitAdminStartDate  = if ($StartDate) { $StartDate.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { $null }
                        jitAdminReason     = $Reason
                        jitAdminCreatedBy  = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                    }
                }
                if (-not [string]::IsNullOrWhiteSpace($User.UsageLocation)) {
                    $Body.usageLocation = $User.UsageLocation
                }
                $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                try {
                    $NewUser = New-GraphPOSTRequest -type POST -Uri 'https://graph.microsoft.com/beta/users' -Body $Json -tenantid $TenantFilter
                    #PWPush
                    $PasswordLink = New-PwPushLink -Payload $Password
                    if ($PasswordLink) {
                        $Password = $PasswordLink
                    }
                    $LogData = @{
                        UserPrincipalName = $User.UserPrincipalName
                        Action            = 'Create'
                        Reason            = $Reason
                        StartDate         = if ($StartDate) { $StartDate.ToString('o') } else { (Get-Date).ToString('o') }
                        Expiration        = $Expiration.ToString('o')
                        ExpirationUTC     = $Expiration.ToUniversalTime().ToString('o')
                        CreatedBy         = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                    }
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Created JIT Admin user: $($User.UserPrincipalName). Reason: $Reason" -Sev 'Info' -LogData $LogData
                    [PSCustomObject]@{
                        id                = $NewUser.id
                        userPrincipalName = $NewUser.userPrincipalName
                        password          = $Password
                    }
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-Information "Error creating user: $ErrorMessage"
                    throw $ErrorMessage
                }
            }
            'AddRoles' {
                $Message = "Added admin roles to user $($UserObj.displayName) ($($UserObj.userPrincipalName)). Reason: $Reason"
                $LogData = @{
                    UserPrincipalName = $UserObj.userPrincipalName
                    UserId            = $UserObj.id
                    DisplayName       = $UserObj.displayName
                    Action            = 'AddRoles'
                    Roles             = $Roles
                    Reason            = $Reason
                    StartDate         = if ($StartDate) { $StartDate.ToString('o') } else { (Get-Date).ToString('o') }
                    Expiration        = $Expiration.ToString('o')
                    ExpirationUTC     = $Expiration.ToUniversalTime().ToString('o')
                    CreatedBy         = $CreatedBy
                }
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info' -LogData $LogData
                return "Added admin roles to user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
            }
            'AddGroups' {
                $Message = "Added group memberships for user $($UserObj.displayName) ($($UserObj.userPrincipalName)). Reason: $Reason"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'AddRolesAndGroups' {
                $Message = "Added admin roles and group memberships for user $($UserObj.displayName) ($($UserObj.userPrincipalName)). Reason: $Reason"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'RemoveRoles' {
                $Message = "Removed admin roles from user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return "Removed admin roles from user $($UserObj.displayName)"
            }
            'RemoveGroups' {
                $Message = "Removed group memberships from user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'RemoveRolesAndGroups' {
                $Message = "Removed admin roles and group memberships from user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'DeleteUser' {
                try {
                    $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/users/$($UserObj.userPrincipalName)" -tenantid $TenantFilter
                    $Message = "Deleted user $($UserObj.displayName) ($($UserObj.userPrincipalName)) with id $($UserObj.id)"
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                    return $Message
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Error deleting user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage" -Sev 'Error'
                    throw "Error deleting user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage"
                }
            }
            'DisableUser' {
                $Body = @{
                    accountEnabled = $false
                }
                $Json = ConvertTo-Json -Depth 5 -InputObject $Body -Compress
                try {
                    Write-Information "Disabling user $($UserObj.displayName) ($($User.UserPrincipalName))"
                    Write-Information $Json
                    Write-Information "https://graph.microsoft.com/beta/users/$($User.UserPrincipalName)"
                    $null = New-GraphPOSTRequest -type PATCH -uri "https://graph.microsoft.com/beta/users/$($User.UserPrincipalName)" -tenantid $TenantFilter -body $Json
                    Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $User.UserPrincipalName -Clear | Out-Null
                    $Message = "Disabled user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                    return $Message
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Error disabling user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage" -Sev 'Error'
                    throw "Error disabling user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage"
                }
            }
        }
    }
}
