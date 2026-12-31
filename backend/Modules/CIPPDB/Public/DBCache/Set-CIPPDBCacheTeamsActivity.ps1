function Set-CIPPDBCacheTeamsActivity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,

        [string]$QueueId
    )

    try {
        $Type = 'TeamsUserActivityUser'
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Caching Teams activity: $Type" -sev Debug

        $Read = @{}
        New-GraphGetRequest -uri "https://graph.microsoft.com/beta/reports/get$($Type)Detail(period='D30')" -tenantid $TenantFilter | ConvertFrom-Csv | & { process {
                $Read.Any = $true
                [PSCustomObject]@{
                    id           = if ($_.'User Principal Name') { $_.'User Principal Name' }
                    UPN          = $_.'User Principal Name'
                    LastActive   = $_.'Last Activity Date'
                    TeamsChat    = $_.'Team Chat Message Count'
                    CallCount    = $_.'Call Count'
                    MeetingCount = $_.'Meeting Count'
                }
            } } | Add-CIPPDbItem -TenantFilter $TenantFilter -Type "TeamsActivity$Type" -AddCount
        # Only an empty read clears everything: on other reads the switch would also delete an overlapping sync's rows
        if (-not $Read.Any) { Add-CIPPDbItem -TenantFilter $TenantFilter -Type "TeamsActivity$Type" -Data @() -AddCount -ClearOnEmpty }
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams activity: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
