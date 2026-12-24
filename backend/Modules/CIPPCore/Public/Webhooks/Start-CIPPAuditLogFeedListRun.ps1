function Start-CIPPAuditLogFeedListRun {
    <#
    .SYNOPSIS
        Queues the list run: listing tasks of up to 50 tenants each, fanned out to blob batch runs after.
    .DESCRIPTION
        Each task carries its tenants' due content types and cursor rows. A content type is left out while it is in backoff
        (NextAttemptUtc in the future); everything else is listed on every tick. A tenant whose token for the Office 365 Management API is known to have failed is left out
        as well, as the cache collection leaves out tenants it cannot get a token for: Get-GraphToken keeps the failure
        for a while, so asking again only repeats it. Listing is waiting on Microsoft, so one task lists many tenants at
        once. The run's post-execution, AuditLogFeedFanOutV3, batches every pending AuditLogFeedBlobs row; with
        no tenant due it runs now, so rows left from an earlier round still go out. Returns the number of listing tasks queued.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Tenants)

    $Now = [datetime]::UtcNow
    $CycleId = $Now.ToString('yyyyMMddHHmmss')
    $CursorTable = Get-CippTable -TableName 'AuditLogFeedCursor'
    $Cursors = @{}
    foreach ($Row in @(Get-CIPPAzDataTableEntity @CursorTable)) { $Cursors['{0}|{1}' -f $Row.PartitionKey, $Row.RowKey] = $Row }
    $GrantType = if ([System.Environment]::GetEnvironmentVariable('CertificateAuthMode')) { 'refresh_token_certificate' } else { 'refresh_token' }
    $CanKeyTokens = $null -ne ('CIPP.CIPPTokenCache' -as [type])
    # Cursors used to be keyed by the tenant's default domain: a tenant's are moved to its customerId the first time it is seen.
    $Moved = [System.Collections.Generic.List[object]]::new()
    foreach ($Tenant in $Tenants) {
        foreach ($ContentType in $Tenant.ContentTypes) {
            $Old = $Cursors['{0}|{1}' -f $Tenant.defaultDomainName, $ContentType]
            $NewKey = '{0}|{1}' -f $Tenant.customerId, $ContentType
            if (-not $Old -or $Cursors.ContainsKey($NewKey)) { continue }
            $Copy = @{}
            foreach ($Property in $Old.PSObject.Properties) { if ($Property.Name -notin 'ETag', 'Timestamp') { $Copy[$Property.Name] = $Property.Value } }
            $Copy.PartitionKey = [string]$Tenant.customerId
            $Moved.Add(@{ Old = @{ PartitionKey = [string]$Old.PartitionKey; RowKey = [string]$Old.RowKey }; New = $Copy })
            $Cursors[$NewKey] = [pscustomobject]$Copy
        }
    }

    $Due = foreach ($Tenant in $Tenants) {
        if ($CanKeyTokens) {
            $TokenKey = [CIPP.CIPPTokenCache]::BuildKey([string]$Tenant.customerId, 'https://manage.office.com/.default', $false, [string]$env:ApplicationID, $GrantType)
            if ([CIPP.CIPPTokenCache]::Lookup("$TokenKey|failed", 0).Found) { continue }
        }
        $TenantCursors = @{}
        $ContentTypes = foreach ($ContentType in $Tenant.ContentTypes) {
            $Cursor = $Cursors['{0}|{1}' -f $Tenant.customerId, $ContentType]
            if ($Cursor.NextAttemptUtc -and ([datetimeoffset]$Cursor.NextAttemptUtc).UtcDateTime -gt $Now) { continue }
            if ($Cursor) {
                $TenantCursors[$ContentType] = @{ ListFromUtc = $Cursor.ListFromUtc; LastEndUtc = $Cursor.LastEndUtc; ListedThroughUtc = $Cursor.ListedThroughUtc; Attempts = [int]$Cursor.Attempts; LastErrorCode = [string]$Cursor.LastErrorCode }
            }
            $ContentType
        }
        if ($ContentTypes) { [pscustomobject]@{ TenantFilter = $Tenant.defaultDomainName; TenantId = $Tenant.customerId; ContentTypes = @($ContentTypes); Cursors = $TenantCursors } }
    }
    $Due = @($Due)
    if (-not $PSCmdlet.ShouldProcess('AuditLogFeedListV3', "List the audit log feed for $($Due.Count) tenant(s)")) { return 0 }
    if ($Moved.Count -gt 0) {
        Add-CIPPAzDataTableEntity @CursorTable -Entity @($Moved.New) -Force
        Remove-CIPPAzDataTableEntity @CursorTable -Entity @($Moved.Old) -Force
    }
    if ($Due.Count -eq 0) {
        Push-AuditLogFeedFanOutV3 -Item @{ Parameters = @{ CycleId = $CycleId; CycleStartUtc = $Now.ToString('o'); Run = 0 } }
        return 0
    }
    $Batch = for ($i = 0; $i -lt $Due.Count; $i += 50) {
        [pscustomobject]@{ FunctionName = 'AuditLogFeedListV3'; CycleId = $CycleId; Tenants = @($Due[$i..([Math]::Min($i + 49, $Due.Count - 1))]) }
    }
    $Batch = @($Batch)
    $null = Start-CIPPOrchestrator -InputObject ([pscustomobject]@{
            OrchestratorName = 'AuditLogFeedListV3'
            Batch            = $Batch
            SkipLog          = $true
            # Ahead of cache, tests and standards runs, which otherwise hold collection back until they finish.
            Priority         = 0
            PostExecution    = @{ FunctionName = 'AuditLogFeedFanOutV3'; Parameters = @{ CycleId = $CycleId; CycleStartUtc = $Now.ToString('o'); Run = 0 } }
        })
    $Batch.Count
}
