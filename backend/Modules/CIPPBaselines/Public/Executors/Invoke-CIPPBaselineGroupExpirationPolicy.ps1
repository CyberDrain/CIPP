function Invoke-CIPPBaselineGroupExpirationPolicy {
    <#
    .SYNOPSIS
        GroupExpirationPolicy executor: creates or updates the tenant's group lifecycle policy.
    .DESCRIPTION
        A tenant holds at most one policy, so the write is POST when none exists and PATCH by id
        otherwise, decided on a live read (the cache can predate a policy an earlier run created).
        All and Selected write all three fields, then Selected adds and removes the hook's
        addGroupIds / removeGroupIds; None only switches managedGroupTypes off on an existing policy
        and never creates one. Graph rejects any write without a valid notification email.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        # The prepare hook's result; carries the selected groups to add and remove.
        $Current
    )

    $Mode = "$($Remediate.managedGroupTypes)"
    if ($Mode -notin @('All', 'Selected', 'None')) { throw "GroupExpirationPolicy: unsupported mode '$Mode'." }
    $Existing = @(New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies' -tenantid $TenantFilter)[0]

    if ($Mode -eq 'None') {
        if (-not $Existing.id) { return [PSCustomObject]@{ Changed = $false } }
        $Body = ConvertTo-Json -Compress -InputObject ([PSCustomObject]@{ managedGroupTypes = 'None' })
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/v1.0/groupLifecyclePolicies/$($Existing.id)" -tenantid $TenantFilter -type PATCH -body $Body
        return
    }

    $Days = [int]$Remediate.groupLifetimeInDays
    if ($Days -lt 30) { throw "GroupExpirationPolicy: the group lifetime must be 30 days or more, not '$($Remediate.groupLifetimeInDays)'." }
    $Emails = (@(("$($Remediate.alternateNotificationEmails)" -split ';').Trim()) -ne '') -join ';'
    if (-not $Emails) { throw 'GroupExpirationPolicy: no notification email configured to write.' }
    $Body = ConvertTo-Json -Compress -InputObject ([PSCustomObject]@{
            groupLifetimeInDays         = $Days
            managedGroupTypes           = $Mode
            alternateNotificationEmails = $Emails
        })

    if ($Existing.id) {
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/v1.0/groupLifecyclePolicies/$($Existing.id)" -tenantid $TenantFilter -type PATCH -body $Body
        $PolicyId = $Existing.id
    } else {
        $PolicyId = (New-GraphPOSTRequest -uri 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies' -tenantid $TenantFilter -type POST -body $Body).id
    }

    if ($Mode -ne 'Selected') { return }
    $Requests = @(
        foreach ($Id in @($Current.addGroupIds).Where({ $_ })) { @{ id = "add-$Id"; method = 'POST'; url = "/groupLifecyclePolicies/$PolicyId/addGroup"; body = @{ groupId = $Id }; headers = @{ 'Content-Type' = 'application/json' } } }
        foreach ($Id in @($Current.removeGroupIds).Where({ $_ })) { @{ id = "remove-$Id"; method = 'POST'; url = "/groupLifecyclePolicies/$PolicyId/removeGroup"; body = @{ groupId = $Id }; headers = @{ 'Content-Type' = 'application/json' } } }
    )
    if ($Requests.Count -eq 0) { return }
    # A cache older than the policy may ask for a change already made; Graph then answers 'already present' / 'not present'.
    $Failed = @(foreach ($Result in @(New-GraphBulkRequest -Requests $Requests -tenantid $TenantFilter -Version 'v1.0')) {
            if (([int]$Result.status -lt 200 -or [int]$Result.status -gt 299) -and "$($Result.body.error.message)" -notmatch 'is already present in the policy|is not present in the policy') {
                "$($Result.id): $($Result.body.error.message)"
            }
        })
    if ($Failed.Count -gt 0) { throw "GroupExpirationPolicy: $($Failed.Count) of $($Requests.Count) group changes failed. $($Failed -join ' | ')" }
}
