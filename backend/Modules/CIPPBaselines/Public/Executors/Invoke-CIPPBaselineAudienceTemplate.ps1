function Invoke-CIPPBaselineAudienceTemplate {
    <#
    .SYNOPSIS
        AudienceTemplate executor: makes a group's name, description and members (users, devices, groups) match an audience.
    .DESCRIPTION
        Works from what the prepare hook read: the group's members of the types the audience has rules for, as the Groups cache holds them (nothing is read
        live; the engine refreshes the Groups cache after a run that changed the group) and the change limits it
        already applied. For a group that exists it records the group's id for the audience in the AudienceTargets
        table when adopting, turns a dynamic security group into an assigned one, and renames it or updates its
        description when the audience's have changed. With no group it creates one through New-CIPPAudienceGroup,
        which claims the audience's row first, so a CA policy or enrollment restriction creating the same group at the
        same time ends up with this one.

        Members are added and removed by the difference: through Graph $batch for a security group, through Exchange
        (adding by mail address, removing by UPN) for a mail-enabled security group. A member that is already there or already gone counts as
        done. Owners the audience names are added and, when it removes members, owners it does not name are removed
        (never all of them): through Graph $batch, or the group's ManagedBy list in Exchange for a mail-enabled group.
        Partial failures are logged and left to the next run; a run where every change failed throws. Writes one
        summary line to the logbook.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )
    if (-not $Current.audienceId) { return }
    $Name = "$($Current.groupName)"
    $GroupId = "$($Current.groupId)"
    $Mail = $Current.mailEnabled -eq $true
    $Done = [System.Collections.Generic.List[string]]::new()
    $Wanted = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Current.memberIds), [StringComparer]::OrdinalIgnoreCase)
    $Present = if ($GroupId -and $Current.present) { $Current.present } else { @{} }

    if (-not $GroupId) {
        $Audience = @{ GUID = $Current.audienceId; name = $Name; description = $Current.newDescription; groupType = ($Mail ? 'mailEnabledSecurity' : 'security'); roleAssignable = $Current.roleAssignable }
        $New = New-CIPPAudienceGroup -TenantFilter $TenantFilter -Audience $Audience -Replace "$($Current.staleGroupId)"
        $GroupId = $New.GroupId
        $Done.Add($(if ($New.Created) { 'group created' } else { 'group found' }))
    }

    # Recorded before any change to an adopted group; New-CIPPAudienceGroup records a group it creates.
    if ($Done.Count -eq 0 -and $Current.record -eq $true) {
        $Table = Get-CippTable -tablename 'AudienceTargets'
        Add-CIPPAzDataTableEntity @Table -Force -Entity @{
            PartitionKey = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
            RowKey       = "$($Current.audienceId)"
            GroupId      = $GroupId
            Kind         = $Mail ? 'mailEnabledSecurity' : 'security'
        }
        $Done.Add($(if ($Current.dynamic -eq $true) { 'group adopted and made assigned' } else { 'group adopted' }))
    }
    if ($Done -notcontains 'group created' -and $Done -notcontains 'group found' -and ($Current.rename -eq $true -or $Current.describe -eq $true -or $Current.dynamic -eq $true)) {
        if ($Mail) {
            $Params = @{ Identity = $GroupId; BypassSecurityGroupManagerCheck = $true }
            if ($Current.rename -eq $true) { $Params.DisplayName = $Name }
            if ($Current.describe -eq $true) { $Params.Description = "$($Current.newDescription)" }
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-DistributionGroup' -cmdParams $Params
        } else {
            $Patch = [ordered]@{}
            if ($Current.rename -eq $true) { $Patch.displayName = $Name }
            if ($Current.describe -eq $true) { $Patch.description = "$($Current.newDescription)" }
            if ($Current.dynamic -eq $true) { $Patch.groupTypes = @($Current.groupTypes) }
            $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/v1.0/groups/$GroupId" -tenantid $TenantFilter -type PATCH -body ([CIPP.CippJson]::ToJson($Patch, 5))
        }
        if ($Current.rename -eq $true) { $Done.Add("renamed to '$Name'") }
        if ($Current.describe -eq $true) { $Done.Add('description updated') }
    }

    $ToAdd = @(foreach ($Id in $Wanted) { if (-not $Present.ContainsKey($Id)) { $Id } })
    $ToRemove = if ($Current.removeMembers -eq $false) { @() } else { @(foreach ($Id in $Present.PSBase.Keys) { if (-not $Wanted.Contains($Id)) { $Id } }) }
    $PresentOwners = if ($GroupId -and $Current.presentOwners) { $Current.presentOwners } else { @{} }
    $OwnerUpns = if ($Current.ownerUpns) { $Current.ownerUpns } else { @{} }
    $OwnersToAdd = @(foreach ($Id in @($Current.ownerIds)) { if ($Id -and -not $PresentOwners.ContainsKey($Id)) { $Id } })
    $OwnersToRemove = if ($Current.removeMembers -eq $false -or @($Current.ownerIds).Count -eq 0) { @() } else {
        $WantedOwners = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Current.ownerIds), [StringComparer]::OrdinalIgnoreCase)
        @(foreach ($Id in $PresentOwners.PSBase.Keys) { if (-not $WantedOwners.Contains($Id)) { $Id } })
    }
    $Skipped = if ([int]$Current.noMail -gt 0) { " $($Current.noMail) matching users have no mail address and are not in the mail-enabled group." }
    $Total = $ToAdd.Count + $ToRemove.Count + $OwnersToAdd.Count + $OwnersToRemove.Count
    if ($Total -eq 0) {
        if ($Done.Count -gt 0 -or $Skipped) { Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Audience '$Name': $(if ($Done.Count) { "$($Done -join ', '); " })members already match.$Skipped" -Sev 'Info' }
        return [PSCustomObject]@{ Changed = $Done.Count -gt 0 }
    }

    $Failed = 0
    $FailureDetail = [System.Collections.Generic.List[string]]::new()
    if ($Mail) {
        $Operations = [System.Collections.Generic.List[object]]::new()
        $Cmdlets = [System.Collections.Generic.List[object]]::new()
        $Changes = @(
            foreach ($Id in $ToAdd) { @{ Cmdlet = 'Add-DistributionGroupMember'; Member = "$($Current.addresses[$Id])" } }
            foreach ($Id in $ToRemove) { @{ Cmdlet = 'Remove-DistributionGroupMember'; Member = $Present[$Id] } }
        )
        foreach ($Change in $Changes) {
            $OperationGuid = [guid]::NewGuid().ToString()
            $Parameters = @{ Identity = $GroupId; Member = $Change.Member; BypassSecurityGroupManagerCheck = $true }
            if ($Change.Cmdlet -like 'Remove-*') { $Parameters.Confirm = $false }
            $Cmdlets.Add(@{ CmdletInput = @{ CmdletName = $Change.Cmdlet; Parameters = $Parameters }; OperationGuid = $OperationGuid })
            $Operations.Add(@{ OperationGuid = $OperationGuid; target = $Change.Member; cmdlet = $Change.Cmdlet })
        }
        foreach ($Result in Resolve-CippExoBulkResult -Response (New-ExoBulkRequest -tenantid $TenantFilter -cmdletArray @($Cmdlets)) -Operations $Operations) {
            if ($Result.Success -or "$($Result.ErrorMessage)" -match 'already a member|isn.t a member|is not a member') { continue }
            $Failed++
            if ($FailureDetail.Count -lt 5) { $FailureDetail.Add("$($Result.Operation.cmdlet) $($Result.Operation.target) -> $($Result.ErrorMessage)") }
        }
        if ($OwnersToAdd.Count + $OwnersToRemove.Count -gt 0) {
            $ManagedBy = @{ '@odata.type' = '#Exchange.GenericHashTable' }
            if ($OwnersToAdd.Count) { $ManagedBy.Add = @(foreach ($Id in $OwnersToAdd) { "$($OwnerUpns[$Id])" }) }
            if ($OwnersToRemove.Count) { $ManagedBy.Remove = @(foreach ($Id in $OwnersToRemove) { "$($PresentOwners[$Id])" }) }
            try {
                $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-DistributionGroup' -cmdParams @{ Identity = $GroupId; ManagedBy = $ManagedBy; BypassSecurityGroupManagerCheck = $true }
            } catch {
                $Failed += $OwnersToAdd.Count + $OwnersToRemove.Count
                if ($FailureDetail.Count -lt 5) { $FailureDetail.Add("Set-DistributionGroup ManagedBy -> $($_.Exception.Message)") }
            }
        }
    } else {
        $Requests = [System.Collections.Generic.List[object]]::new()
        foreach ($Id in $ToAdd) {
            $Requests.Add(@{
                    id      = "$($Requests.Count)"
                    method  = 'POST'
                    url     = "/groups/$GroupId/members/`$ref"
                    body    = @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$Id" }
                    headers = @{ 'Content-Type' = 'application/json' }
                })
        }
        foreach ($Id in $OwnersToAdd) {
            $Requests.Add(@{
                    id      = "$($Requests.Count)"
                    method  = 'POST'
                    url     = "/groups/$GroupId/owners/`$ref"
                    body    = @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$Id" }
                    headers = @{ 'Content-Type' = 'application/json' }
                })
        }
        foreach ($Id in $ToRemove) {
            $Requests.Add(@{ id = "$($Requests.Count)"; method = 'DELETE'; url = "/groups/$GroupId/members/$Id/`$ref" })
        }
        foreach ($Id in $OwnersToRemove) {
            $Requests.Add(@{ id = "$($Requests.Count)"; method = 'DELETE'; url = "/groups/$GroupId/owners/$Id/`$ref" })
        }
        foreach ($Response in @(New-GraphBulkRequest -tenantid $TenantFilter -Requests $Requests -Version 'v1.0')) {
            $Status = [int]$Response.status
            $Request = $Requests[[int]$Response.id]
            $AlreadyDone = ($Status -ge 200 -and $Status -le 299) -or
                ($Request.method -eq 'POST' -and $Status -eq 400 -and "$($Response.body.error.message)" -like '*already exist*') -or
                ($Request.method -eq 'DELETE' -and $Status -eq 404)
            if ($AlreadyDone) { continue }
            $Failed++
            if ($FailureDetail.Count -lt 5) { $FailureDetail.Add("$($Request.method) $($Request.url) -> $Status $($Response.body.error.message)") }
        }
    }

    $OwnerText = if ($OwnersToAdd.Count + $OwnersToRemove.Count) { ", $($OwnersToAdd.Count) owners to add, $($OwnersToRemove.Count) to remove" }
    $Summary = "Audience '$Name': $($Total - $Failed) of $Total membership changes made ($($ToAdd.Count) to add, $($ToRemove.Count) to remove$OwnerText)$(if ($Done.Count) { "; $($Done -join ', ')" }).$Skipped"
    if ($Failed -gt 0) { $Summary += " Failed: $($FailureDetail -join ' | ')" }
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message $Summary -Sev ($Failed -gt 0 ? 'Warning' : 'Info')
    if ($Failed -eq $Total) { throw "Audience '$Name': all $Failed membership changes failed. $($FailureDetail[0])" }
}
