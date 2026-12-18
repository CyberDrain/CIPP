Function Invoke-ExecOneDriveShortCut {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.ReadWrite
    .SYNOPSIS
        Creates a OneDrive shortcut to a SharePoint library for one or more users, or for every user in a group.
    .DESCRIPTION
        Accepts one { username, userid, siteUrl, destination, optional shortcutName, tenantFilter } object or an array of them (the Users table bulk action). An entry with a groupId instead of a user (the Groups table action) is expanded to the group's user members, nested groups included. Every user is attempted: a failure for one user (for example a shortcut that already exists) is reported in its place and does not stop the remaining users, so a bulk rollout never has to be re-run to find out where it got to. The response is one result per user plus a summary line, and only returns an error status when no user succeeded.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Headers = $Request.Headers

    $Results = [System.Collections.Generic.List[object]]::new()
    $Add = { param($Text, $State) $Results.Add([pscustomobject]@{ resultText = $Text; state = $State }) }

    # One object from the user page, an array of them from the Users table bulk action, or groups whose user members (nested included) each get the shortcut
    try {
        $Entries = @(foreach ($Entry in @($Request.Body | Where-Object { $_ })) {
                if (-not $Entry.groupId) {
                    $Entry
                } else {
                    $Members = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/groups/$($Entry.groupId)/transitiveMembers/microsoft.graph.user?`$select=id,userPrincipalName&`$top=999" -tenantid $Entry.tenantFilter
                    foreach ($Member in $Members) {
                        [pscustomobject]@{
                            tenantFilter = $Entry.tenantFilter
                            username     = $Member.userPrincipalName
                            userid       = $Member.id
                            location     = $Entry.location
                            siteUrl      = $Entry.siteUrl
                            destination  = $Entry.destination
                            shortcutName = $Entry.shortcutName
                        }
                    }
                }
            })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Headers -API 'Create OneDrive shortcut' -tenant (@($Request.Body)[0].tenantFilter) -message "Could not list the group members to create OneDrive shortcuts for: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        & $Add "Could not list the group members: $($ErrorMessage.NormalizedError)" 'error'
        return ([HttpResponseContext]@{
                StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
                Body       = @{'Results' = $Results.ToArray() }
            })
    }

    if ($Entries.Count -eq 0) {
        & $Add 'No users were supplied to create a OneDrive shortcut for, or the selected group has no user members.' 'error'
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{'Results' = $Results.ToArray() }
            })
    }

    $Failed = 0
    foreach ($Entry in $Entries) {
        $TenantFilter = $Entry.tenantFilter
        $Username = $Entry.username
        $UserId = $Entry.userid
        # Site, optional document library (its URL) and optional folder in that library; siteUrl is the single-URL form
        $Location = $Entry.location
        $Library = [string]($Location.library.value ?? $Location.library)
        $URL = if ($Library) {
            $Library
        } elseif ($Location.site) {
            [string]($Location.site.value ?? $Location.site)
        } elseif ($Entry.siteUrl -is [psobject] -and $Entry.siteUrl.PSObject.Properties['value']) {
            $Entry.siteUrl.value
        } else {
            $Entry.siteUrl
        }
        if ($Library -and $Location.folder) { $URL = '{0}/{1}' -f $URL.TrimEnd('/'), ([string]$Location.folder).Trim('/') }
        $Destination = $Entry.destination
        if ($Destination -is [psobject] -and $Destination.PSObject.Properties['value']) {
            $Destination = $Destination.value
        }
        if ([string]::IsNullOrWhiteSpace([string]$Destination)) {
            $Destination = 'root'
        }

        $ShortcutName = [string]$Entry.shortcutName

        try {
            $Message = New-CIPPOneDriveShortCut -Username $Username -UserId $UserId -TenantFilter $TenantFilter -URL $URL -Destination $Destination -ShortcutName $ShortcutName -Headers $Headers
            & $Add $Message 'success'
        } catch {
            # New-CIPPOneDriveShortCut has already logged the failure; record it and carry on with the next user
            $Failed++
            & $Add $_.Exception.Message 'error'
        }
    }

    if ($Entries.Count -gt 1) {
        $Succeeded = $Entries.Count - $Failed
        $SummaryState = if ($Failed -eq 0) { 'success' } elseif ($Succeeded -eq 0) { 'error' } else { 'warning' }
        & $Add "Created OneDrive shortcuts for $Succeeded of $($Entries.Count) users. $Failed failed; see the entries above for the users to address manually." $SummaryState
    }

    $StatusCode = Get-CippBulkStatusCode -Total $Entries.Count -Failed $Failed

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{'Results' = $Results.ToArray() }
        })
}
