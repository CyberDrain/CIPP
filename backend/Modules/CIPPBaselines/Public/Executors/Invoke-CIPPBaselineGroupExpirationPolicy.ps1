function Invoke-CIPPBaselineGroupExpirationPolicy {
    <#
    .SYNOPSIS
        GroupExpirationPolicy executor: creates or updates the tenant's group lifecycle policy.
    .DESCRIPTION
        A tenant holds at most one policy, so the write is POST when none exists and PATCH by id
        otherwise, decided on a live read (the cache can predate a policy an earlier run created).
        All writes all three fields; None only switches managedGroupTypes off on an existing policy
        and never creates one. Graph rejects any write without a valid notification email.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        # The read result. Unused here - the write reads live state instead.
        $Current
    )

    $Mode = "$($Remediate.managedGroupTypes)"
    if ($Mode -notin @('All', 'None')) { throw "GroupExpirationPolicy: unsupported mode '$Mode'." }
    $Existing = @(New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies' -tenantid $TenantFilter)[0]

    if ($Mode -eq 'None') {
        if (-not $Existing.id) { return [PSCustomObject]@{ Changed = $false } }
        $Body = ConvertTo-Json -Compress -InputObject ([PSCustomObject]@{ managedGroupTypes = 'None' })
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/v1.0/groupLifecyclePolicies/$($Existing.id)" -tenantid $TenantFilter -type PATCH -body $Body
        return
    }

    $Emails = (@(("$($Remediate.alternateNotificationEmails)" -split ';').Trim()) -ne '') -join ';'
    if (-not $Emails) { throw 'GroupExpirationPolicy: no notification email configured to write.' }
    $Body = ConvertTo-Json -Compress -InputObject ([PSCustomObject]@{
            groupLifetimeInDays         = [int]$Remediate.groupLifetimeInDays
            managedGroupTypes           = 'All'
            alternateNotificationEmails = $Emails
        })

    if ($Existing.id) {
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/v1.0/groupLifecyclePolicies/$($Existing.id)" -tenantid $TenantFilter -type PATCH -body $Body
    } else {
        $null = New-GraphPOSTRequest -uri 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies' -tenantid $TenantFilter -type POST -body $Body
    }
}
