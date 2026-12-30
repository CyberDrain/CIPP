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

        New-GraphGetRequest -uri "https://graph.microsoft.com/beta/reports/get$($Type)Detail(period='D30')" -tenantid $TenantFilter | ConvertFrom-Csv | & { process {
                [PSCustomObject]@{
                    id           = if ($_.'User Principal Name') { $_.'User Principal Name' }
                    UPN          = $_.'User Principal Name'
                    LastActive   = $_.'Last Activity Date'
                    TeamsChat    = $_.'Team Chat Message Count'
                    CallCount    = $_.'Call Count'
                    MeetingCount = $_.'Meeting Count'
                }
            } } | Add-CIPPDbItem -TenantFilter $TenantFilter -Type "TeamsActivity$Type" -AddCount
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams activity: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
