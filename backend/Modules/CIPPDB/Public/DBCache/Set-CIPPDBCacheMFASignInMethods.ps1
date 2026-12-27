function Set-CIPPDBCacheMFASignInMethods {
    <#
    .SYNOPSIS
        Looks up every enabled user's registered MFA methods and sign-in preference on a tenant without Entra ID P1

    .DESCRIPTION
        Started by a manual MFA report sync (Set-CIPPDBCacheMFAState -OnDemand), never by the nightly run, and at
        most once every 7 days per tenant. Without P1 Graph refuses the registration report, so this takes two
        calls per user. Users are split into parts of about five minutes each, run one after another on one
        worker. The MFA report merges the result; the dashboard does not read it.

        Trigger: /api/ExecCIPPDBCache?Name=MFAState&TenantFilter=...

    .PARAMETER TenantFilter
        The tenant to look up

    .PARAMETER QueueId
        Optional queue ID for progress tracking
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId
    )

    try {
        $Status = Get-CIPPMFASignInMethodStatus -TenantFilter $TenantFilter
        if (-not $Status.Due) {
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "MFA methods lookup skipped: $($Status.Message)" -sev Info
            return
        }

        $UserIds = @((New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/users?$filter=accountEnabled eq true&$select=id&$top=999' -tenantid $TenantFilter).id)
        if ($UserIds.Count -eq 0) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFASignInMethods' -Data @() -ClearOnEmpty -AddCount
            return
        }

        # Measured under Graph throttling: about 0.75 users a second (two calls each), so 225 users is about five minutes
        $PartSize = 225
        $ScanId = [guid]::NewGuid().ToString()
        $Batch = for ($i = 0; $i -lt $UserIds.Count; $i += $PartSize) {
            $Last = [Math]::Min($i + $PartSize, $UserIds.Count) - 1
            [PSCustomObject]@{
                FunctionName = 'DBCacheMFASignInMethods'
                TenantFilter = $TenantFilter
                UserIds      = @($UserIds[$i..$Last])
                ScanId       = $ScanId
                First        = $i -eq 0
                QueueId      = $QueueId
                QueueName    = "MFA methods lookup - $TenantFilter (users $($i + 1)-$($Last + 1))"
            }
        }

        $InstanceId = Start-CIPPOrchestrator -InputObject ([PSCustomObject]@{
                Batch            = @($Batch)
                OrchestratorName = "MFASignInMethods_$TenantFilter"
                Sequential       = $true
                AllowCollision   = $false
                SkipLog          = $true
            })
        if ("$InstanceId" -like '*-Skipped') { return }
        # The sync's progress tracker keeps going until every part is done
        if ($QueueId) {
            try {
                Update-CippQueueEntry -RowKey $QueueId -TotalTasks @($Batch).Count -IncrementTotalTasks
            } catch {
                Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "MFA methods lookup: could not add its parts to the sync's progress tracker: $($_.Exception.Message)" -sev Warning
            }
        }
        $Minutes = [Math]::Max(1, [Math]::Ceiling($UserIds.Count / 0.75 / 60))
        $Parts = @($Batch).Count
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "MFA methods lookup started for $($UserIds.Count) enabled $(if ($UserIds.Count -eq 1) { 'user' } else { 'users' }) in $Parts $(if ($Parts -eq 1) { 'part' } else { 'parts' }), roughly $Minutes $(if ($Minutes -eq 1) { 'minute' } else { 'minutes' })" -sev Info
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to start the MFA methods lookup: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
