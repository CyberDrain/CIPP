function Invoke-AddAudienceTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.Group.ReadWrite
    .DESCRIPTION
        Creates or updates an audience template: rules for the users, devices and groups that belong in a group, which baselines deploy to a security group or a mail-enabled security group in each tenant. The group takes the audience's name, which cannot change once saved, and follows its description. adoptExisting takes over a group with the audience's name when exactly one exists (a dynamic security group becomes assigned); recreateIfMissing creates the group again if it is deleted. alwaysInclude adds named users whatever the rules say; ownerList and ownerRules set the group's owners. The rule is checked before it is saved, including the audiences it uses; an audience that leads back to itself is refused.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Headers = $Request.Headers
    $APIName = $Request.Params.CIPPEndpoint

    # The audience's name, shown wherever the audience can be picked; also its group's name in every tenant
    $Name = "$($Request.Body.name)".Trim()
    if (-not $Name) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'An audience needs a name.' } })
    }
    if ($Name.Length -gt 256) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "An audience's name can be at most 256 characters, the longest group name Entra allows." } })
    }
    # The rules for each member type the group holds: { users; devices; groups }, each { match = 'all' | 'any'; conditions = [...] }
    $Rules = $Request.Body.rules
    # Users added whatever the rules say: UPNs, or display names one member user has; %variables% allowed
    $AlwaysInclude = @(foreach ($Pin in @($Request.Body.alwaysInclude)) { if ("$($Pin.value ?? $Pin)".Trim()) { "$($Pin.value ?? $Pin)".Trim() } })
    # The group's owners: UPNs, or display names one member user has; %variables% allowed
    $OwnerList = @(foreach ($Pin in @($Request.Body.ownerList)) { if ("$($Pin.value ?? $Pin)".Trim()) { "$($Pin.value ?? $Pin)".Trim() } })
    # Users who match this rule ({ match; conditions }) become owners of the group
    $OwnerRules = $Request.Body.ownerRules
    $Types = @(foreach ($Type in 'users', 'devices', 'groups') { if ($null -ne $Rules.$Type -or ($Type -eq 'users' -and $AlwaysInclude.Count -gt 0)) { $Type } })
    if ($Types.Count -eq 0) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'An audience needs rules for users, devices or groups, or users to always include.' } })
    }
    if ($OwnerList.Count -gt 100) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'A group can have at most 100 owners.' } })
    }
    if ($AlwaysInclude.Count + $OwnerList.Count -gt 200) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'An audience can name at most 200 users across always included users and owners.' } })
    }
    # The GUID of the audience to update; a new audience gets one
    if ($Request.Body.GUID -and -not [guid]::TryParse("$($Request.Body.GUID)", [ref][guid]::Empty)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "'$($Request.Body.GUID)' is not an audience id." } })
    }
    # Becomes the managed group's description; Entra allows 1,024 characters
    if ("$($Request.Body.description)".Length -gt 1024) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "An audience's description can be at most 1,024 characters." } })
    }
    # The kind of group the audience keeps: 'security' (default) or 'mailEnabledSecurity'
    $GroupType = "$($Request.Body.groupType ?? 'security')"
    $OnlyUsers = $Types.Count -eq 1 -and $Types[0] -eq 'users'
    if (-not $OnlyUsers -and $GroupType -ne 'security') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Only users can be members of a mail-enabled security group; use a security group for devices or groups.' } })
    }
    # Create role-assignable groups, which Entra roles can be assigned to. Security groups only; fixed once saved.
    $RoleAssignable = $Request.Body.roleAssignable -eq $true
    if ($RoleAssignable -and $GroupType -ne 'security') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Only security groups can be role-assignable, not mail-enabled ones.' } })
    }
    if ($RoleAssignable -and -not $OnlyUsers) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'A role-assignable group can only hold users.' } })
    }
    if ($GroupType -notin 'security', 'mailEnabledSecurity') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "An audience's group is 'security' or 'mailEnabledSecurity', not '$GroupType'." } })
    }
    # The largest share of a group's members one run may remove; leave out for no limit
    $Percent = $Request.Body.maxRemovalPercent
    if ($null -ne $Percent -and ($null -eq ($Percent -as [double]) -or ($Percent -as [double]) -lt 0 -or ($Percent -as [double]) -gt 100)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'maxRemovalPercent is a number from 0 to 100.' } })
    }
    $GUID = if ($Request.Body.GUID) { ([guid]"$($Request.Body.GUID)").ToString() } else { (New-Guid).Guid }
    if (-not (Test-CippTemplateWriteAccess -PartitionKey 'AudienceTemplate' -RowKey $GUID)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }

    try {
        $Saved = Get-CIPPAudienceTemplate
        if ($Saved[$GUID] -and "$($Saved[$GUID].name)".Trim() -cne $Name) {
            throw [System.ArgumentException]::new("An audience's name cannot change once it is saved: templates and policies find its group in each tenant by that name. Create a new audience instead.")
        }
        if ($Saved[$GUID] -and "$($Saved[$GUID].groupType ?? 'security')" -ne $GroupType) {
            throw [System.ArgumentException]::new("An audience's group kind cannot change once it is saved: its groups in every tenant are of the old kind. Create a new audience instead.")
        }
        if ($Saved[$GUID] -and ($Saved[$GUID].roleAssignable -eq $true) -ne $RoleAssignable) {
            throw [System.ArgumentException]::new('Whether the groups are role-assignable cannot change once the audience is saved: Microsoft only sets it when a group is created. Create a new audience instead.')
        }
        foreach ($Type in $Types) { $null = Invoke-CIPPAudienceEvaluation -Rule $Rules.$Type -Audiences $Saved -AudienceId $GUID -ObjectType $Type -ValidateOnly -AlwaysInclude $(if ($Type -eq 'users') { $AlwaysInclude }) }
        if ($null -ne $OwnerRules) { $null = Invoke-CIPPAudienceEvaluation -Rule $OwnerRules -Audiences $Saved -AudienceId $GUID -ObjectType 'users' -ValidateOnly }
        $Template = [PSCustomObject]@{
            GUID        = $GUID
            name        = $Name
            # Shown next to the name in pickers and on the audience page
            description = "$($Request.Body.description)"
            rules       = [ordered]@{ users = $Rules.users; devices = $Rules.devices; groups = $Rules.groups }
            alwaysInclude = $AlwaysInclude
            ownerList   = $OwnerList
            ownerRules  = $OwnerRules
            groupType   = $GroupType
            roleAssignable = $RoleAssignable
            # Remove members who no longer match (on unless turned off: off only ever adds members)
            removeMembers = [bool]($Request.Body.removeMembers -ne $false)
            # Take over the group with the audience's name when exactly one exists, instead of reporting it
            adoptExisting = [bool]($Request.Body.adoptExisting -eq $true)
            # Create the group again when it has been deleted (on unless turned off)
            recreateIfMissing = [bool]($Request.Body.recreateIfMissing -ne $false)
            maxRemovalPercent = if ($null -ne $Percent) { [double]$Percent } else { $null }
            # Let a rule that matches nobody empty the group (on unless turned off)
            allowEmptyGroup = [bool]($Request.Body.allowEmptyGroup -ne $false)
        }
        $Table = Get-CippTable -tablename 'templates'
        Add-CIPPAzDataTableEntity @Table -Force -Entity @{
            PartitionKey = 'AudienceTemplate'
            RowKey       = $GUID
            JSON         = [CIPP.CippJson]::ToJson($Template, 30) ?? (ConvertTo-Json -InputObject $Template -Depth 30 -Compress)
        }
        $Result = "Saved audience $Name."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result ($GUID)" -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = "Could not save audience ${Name}: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev ([int]$StatusCode -ge 500 ? 'Error' : 'Warning') -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result; Metadata = @{ GUID = $GUID } }
        })
}
