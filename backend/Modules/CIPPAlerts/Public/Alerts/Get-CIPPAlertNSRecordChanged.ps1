function Get-CIPPAlertNSRecordChanged {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        $TenantFilter,
        [Alias('input')]
        $InputValue
    )

    try {
        $DomainData = Get-CIPPDomainAnalyser -TenantFilter $TenantFilter
        if (-not $DomainData) {
            Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message 'Name server change alert skipped: no domain analyser data available yet' -sev Info
            return
        }

        $PartitionKey = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
        $CacheTable = Get-CippTable -tablename 'CacheNsRecords'
        $Previous = @{}
        foreach ($Row in Get-CIPPAzDataTableEntity @CacheTable -Filter "PartitionKey eq '$PartitionKey'" -ErrorAction Stop) {
            $Previous[$Row.RowKey] = $Row.NSRecords
        }

        $Snapshots = [System.Collections.Generic.List[object]]::new()
        $ChangedDomains = foreach ($Domain in $DomainData) {
            $Current = @(foreach ($NameServer in $Domain.NSRecords) {
                    if ($NameServer) { "$NameServer".TrimEnd('.').ToLowerInvariant() }
                }) | Sort-Object -Unique
            # No name servers is a failed lookup, not a change: keep the stored baseline
            if (-not $Current) { continue }

            $CurrentRecords = $Current -join ', '
            $PreviousRecords = $Previous[$Domain.Domain]
            if ($PreviousRecords -eq $CurrentRecords) { continue }

            $Snapshots.Add(@{
                    PartitionKey = [string]$PartitionKey
                    RowKey       = [string]$Domain.Domain
                    NSRecords    = [string]$CurrentRecords
                })
            # A domain seen for the first time only records its baseline
            if ($PreviousRecords) {
                [PSCustomObject]@{
                    Message         = "$($Domain.Domain): Name servers changed from [$PreviousRecords] to [$CurrentRecords]"
                    Domain          = $Domain.Domain
                    PreviousRecords = $PreviousRecords
                    CurrentRecords  = $CurrentRecords
                    Tenant          = $TenantFilter
                }
            }
        }

        # A change is an event: it stays open until someone has looked at it, not until the next run sees no change
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $ChangedDomains -Append
        if ($Snapshots.Count -gt 0) {
            Add-CIPPAzDataTableEntity @CacheTable -Entity $Snapshots -Force
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Failed to check name server changes: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
    }
}
